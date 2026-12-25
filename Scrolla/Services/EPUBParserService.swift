import Foundation

enum EPUBParserError: LocalizedError {
    case containerNotFound
    case opfNotFound
    case emptySpine

    var errorDescription: String? {
        switch self {
        case .containerNotFound: "无法找到 META-INF/container.xml"
        case .opfNotFound: "无法定位 EPUB OPF 元数据文件"
        case .emptySpine: "该 EPUB 不包含可读的章节内容"
        }
    }
}

struct EPUBImportResult: Sendable {
    let bookId: UUID
    let folderRelativePath: String
    let fileSize: Int64
    let parsed: ParsedEPUB
}

enum EPUBParserService {
    /// Imports an `.epub` file into `Documents/Books/<uuid>/` and parses its contents.
    static func importEPUB(from sourceURL: URL) throws -> EPUBImportResult {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let fileSize = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let bookId = UUID()
        let relativeFolder = "Books/\(bookId.uuidString)"
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destinationURL = docsURL.appendingPathComponent(relativeFolder, isDirectory: true)

        try ZIPArchiveReader.extract(archiveURL: sourceURL, to: destinationURL)
        let parsed = try loadParsedEPUB(from: destinationURL)

        return EPUBImportResult(
            bookId: bookId,
            folderRelativePath: relativeFolder,
            fileSize: fileSize,
            parsed: parsed
        )
    }

    /// Loads an already-extracted EPUB directory.
    static func loadParsedEPUB(from rootDirectory: URL) throws -> ParsedEPUB {
        let containerURL = rootDirectory.appendingPathComponent("META-INF/container.xml")
        guard FileManager.default.fileExists(atPath: containerURL.path) else {
            throw EPUBParserError.containerNotFound
        }

        let containerData = try Data(contentsOf: containerURL)
        guard let opfRelativePath = ContainerXMLParser.parseOPFPath(from: containerData) else {
            throw EPUBParserError.opfNotFound
        }

        let opfURL = rootDirectory.appendingPathComponent(opfRelativePath)
        let opfDirectory = opfURL.deletingLastPathComponent()
        let opfData = try Data(contentsOf: opfURL)

        let opfResult = OPFParser.parse(data: opfData)

        // Resolve cover relative to rootDirectory
        var metadata = opfResult.metadata
        if let coverHref = opfResult.coverHref {
            let decodedHref = coverHref.removingPercentEncoding ?? coverHref
            let coverURL = opfDirectory.appendingPathComponent(decodedHref)
            metadata.coverRelativePath = relativePath(of: coverURL, relativeTo: rootDirectory)
        }

        // Build chapters from spine
        var chapters: [EPUBChapter] = []
        var hrefToSpineIndex: [String: Int] = [:]

        for idref in opfResult.spineIdrefs {
            guard let item = opfResult.manifest[idref] else { continue }
            let decodedHref = item.href.removingPercentEncoding ?? item.href
            let chapterURL = opfDirectory.appendingPathComponent(decodedHref)
            let normalizedHref = normalizeHref(decodedHref)
            hrefToSpineIndex[normalizedHref] = chapters.count

            let html = (try? String(contentsOf: chapterURL, encoding: .utf8))
                ?? (try? String(contentsOf: chapterURL, encoding: .isoLatin1))
                ?? ""
            let paragraphs = extractParagraphs(fromHTML: html)
            let inferredTitle = extractHTMLTitle(fromHTML: html) ?? "第 \(chapters.count + 1) 章"

            chapters.append(
                EPUBChapter(
                    id: idref,
                    index: chapters.count,
                    title: inferredTitle,
                    href: normalizedHref,
                    fileURL: chapterURL,
                    paragraphs: paragraphs
                )
            )
        }

        guard !chapters.isEmpty else {
            throw EPUBParserError.emptySpine
        }

        // Parse TOC (prefer EPUB 3 nav, fallback to EPUB 2 NCX)
        var toc: [EPUBTOCItem] = []
        if let navItem = opfResult.manifest.values.first(where: { ($0.properties ?? "").split(separator: " ").contains("nav") }) {
            let navHref = navItem.href.removingPercentEncoding ?? navItem.href
            let navURL = opfDirectory.appendingPathComponent(navHref)
            if let navData = try? Data(contentsOf: navURL) {
                toc = NavXHTMLParser.parse(data: navData, baseHref: navHref, hrefToSpineIndex: hrefToSpineIndex)
            }
        }

        if toc.isEmpty, let ncxId = opfResult.ncxManifestId, let ncxItem = opfResult.manifest[ncxId] {
            let ncxHref = ncxItem.href.removingPercentEncoding ?? ncxItem.href
            let ncxURL = opfDirectory.appendingPathComponent(ncxHref)
            if let ncxData = try? Data(contentsOf: ncxURL) {
                toc = NCXParser.parse(data: ncxData, baseHref: ncxHref, hrefToSpineIndex: hrefToSpineIndex)
            }
        }

        // Apply TOC titles to chapters when available
        let flatTOC = flattenTOC(toc)
        for item in flatTOC {
            if let spineIdx = item.spineIndex, chapters.indices.contains(spineIdx), !item.title.isEmpty {
                chapters[spineIdx] = EPUBChapter(
                    id: chapters[spineIdx].id,
                    index: chapters[spineIdx].index,
                    title: item.title,
                    href: chapters[spineIdx].href,
                    fileURL: chapters[spineIdx].fileURL,
                    paragraphs: chapters[spineIdx].paragraphs
                )
            }
        }

        // Fallback TOC if none found
        if toc.isEmpty {
            toc = chapters.map {
                EPUBTOCItem(id: "spine-\($0.index)", title: $0.title, href: $0.href, spineIndex: $0.index)
            }
        }

        if metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            metadata.title = rootDirectory.lastPathComponent
        }

        return ParsedEPUB(
            rootDirectory: rootDirectory,
            opfDirectory: opfDirectory,
            metadata: metadata,
            chapters: chapters,
            toc: toc
        )
    }

    // MARK: - HTML Text Extraction

    static func extractParagraphs(fromHTML html: String) -> [String] {
        guard !html.isEmpty else { return [] }

        var cleaned = html
        // Remove head, script, style blocks
        let stripPatterns = [
            "(?is)<head\\b[^>]*>.*?</head>",
            "(?is)<script\\b[^>]*>.*?</script>",
            "(?is)<style\\b[^>]*>.*?</style>"
        ]
        for pattern in stripPatterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        // Insert newline markers at block boundaries
        let blockEndPattern = "(?i)</(p|div|h[1-6]|li|blockquote|tr|section|article)>|<br\\s*/?>"
        cleaned = cleaned.replacingOccurrences(of: blockEndPattern, with: "\n", options: .regularExpression)

        // Strip remaining HTML tags
        cleaned = cleaned.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

        // Decode common HTML entities
        cleaned = decodeHTMLEntities(cleaned)

        return cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func extractHTMLTitle(fromHTML html: String) -> String? {
        let patterns = [
            "(?is)<h[1-3][^>]*>(.*?)</h[1-3]>",
            "(?is)<title[^>]*>(.*?)</title>"
        ]
        for pattern in patterns {
            if let range = html.range(of: pattern, options: .regularExpression) {
                let raw = String(html[range])
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                let decoded = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !decoded.isEmpty {
                    return decoded
                }
            }
        }
        return nil
    }

    private static let entityRegex = try? NSRegularExpression(pattern: "&#(x?[0-9A-Fa-f]+);")

    static func decodeHTMLEntities(_ input: String) -> String {
        var s = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")

        // Numeric entities &#1234; and &#x1A2B;
        if s.contains("&#"), let regex = Self.entityRegex {
            let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
            for match in matches {
                guard let fullRange = Range(match.range, in: s),
                      let numRange = Range(match.range(at: 1), in: s) else { continue }
                let token = String(s[numRange])
                let scalarValue: UInt32? = token.hasPrefix("x") || token.hasPrefix("X")
                    ? UInt32(token.dropFirst(), radix: 16)
                    : UInt32(token, radix: 10)
                if let val = scalarValue, let scalar = UnicodeScalar(val) {
                    s.replaceSubrange(fullRange, with: String(scalar))
                }
            }
        }
        return s
    }

    private static func relativePath(of fileURL: URL, relativeTo baseURL: URL) -> String {
        let basePath = baseURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath.hasPrefix(basePath + "/") {
            return String(filePath.dropFirst(basePath.count + 1))
        }
        return fileURL.lastPathComponent
    }

    private static func normalizeHref(_ href: String) -> String {
        let noFragment = href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? href
        return (noFragment.removingPercentEncoding ?? noFragment)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func flattenTOC(_ items: [EPUBTOCItem]) -> [EPUBTOCItem] {
        var result: [EPUBTOCItem] = []
        for item in items {
            result.append(item)
            result.append(contentsOf: flattenTOC(item.children))
        }
        return result
    }
}

// MARK: - XML Parsers

private final class ContainerXMLParser: NSObject, XMLParserDelegate {
    private var opfPath: String?

    static func parseOPFPath(from data: Data) -> String? {
        let delegate = ContainerXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.opfPath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        if localName == "rootfile", let fullPath = attributeDict["full-path"] {
            opfPath = fullPath
            parser.abortParsing()
        }
    }
}

private final class OPFParser: NSObject, XMLParserDelegate {
    struct Result {
        var metadata: EPUBMetadata
        var manifest: [String: EPUBManifestItem]
        var spineIdrefs: [String]
        var ncxManifestId: String?
        var coverHref: String?
    }

    private var metadata = EPUBMetadata(title: "", author: "未知作者", description: "", language: "zh")
    private var manifest: [String: EPUBManifestItem] = [:]
    private var spineIdrefs: [String] = []
    private var ncxManifestId: String?
    private var coverManifestId: String?
    private var currentElement = ""
    private var currentText = ""

    static func parse(data: Data) -> Result {
        let delegate = OPFParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        var coverHref: String?
        if let coverId = delegate.coverManifestId, let item = delegate.manifest[coverId] {
            coverHref = item.href
        } else if let coverPropItem = delegate.manifest.values.first(where: {
            ($0.properties ?? "").split(separator: " ").contains("cover-image")
        }) {
            coverHref = coverPropItem.href
        }

        return Result(
            metadata: delegate.metadata,
            manifest: delegate.manifest,
            spineIdrefs: delegate.spineIdrefs,
            ncxManifestId: delegate.ncxManifestId,
            coverHref: coverHref
        )
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        currentElement = localName
        currentText = ""

        switch localName {
        case "meta":
            if attributeDict["name"] == "cover", let content = attributeDict["content"] {
                coverManifestId = content
            }
        case "item":
            if let id = attributeDict["id"], let href = attributeDict["href"] {
                let mediaType = attributeDict["media-type"] ?? ""
                let properties = attributeDict["properties"]
                manifest[id] = EPUBManifestItem(id: id, href: href, mediaType: mediaType, properties: properties)
                if mediaType == "application/x-dtbncx+xml" && ncxManifestId == nil {
                    ncxManifestId = id
                }
            }
        case "spine":
            if let toc = attributeDict["toc"] {
                ncxManifestId = toc
            }
        case "itemref":
            if let idref = attributeDict["idref"] {
                spineIdrefs.append(idref)
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            currentElement = ""
            return
        }

        switch localName {
        case "title" where metadata.title.isEmpty:
            metadata.title = trimmed
        case "creator" where metadata.author == "未知作者":
            metadata.author = trimmed
        case "description" where metadata.description.isEmpty:
            metadata.description = trimmed
        case "language":
            metadata.language = trimmed
        default:
            break
        }
        currentElement = ""
    }
}

private final class NCXParser: NSObject, XMLParserDelegate {
    private var stack: [EPUBTOCItem] = []
    private var rootItems: [EPUBTOCItem] = []
    private var currentText = ""
    private var inNavLabel = false
    private let baseDirectory: String
    private let hrefToSpineIndex: [String: Int]

    init(baseHref: String, hrefToSpineIndex: [String: Int]) {
        self.baseDirectory = (baseHref as NSString).deletingLastPathComponent
        self.hrefToSpineIndex = hrefToSpineIndex
    }

    static func parse(data: Data, baseHref: String, hrefToSpineIndex: [String: Int]) -> [EPUBTOCItem] {
        let delegate = NCXParser(baseHref: baseHref, hrefToSpineIndex: hrefToSpineIndex)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.rootItems
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        switch localName {
        case "navPoint":
            let id = attributeDict["id"] ?? UUID().uuidString
            stack.append(EPUBTOCItem(id: id, title: "", href: "", spineIndex: nil, children: []))
        case "navLabel":
            inNavLabel = true
        case "text" where inNavLabel:
            currentText = ""
        case "content":
            if let src = attributeDict["src"], !stack.isEmpty {
                let resolved = resolveHref(src, relativeTo: baseDirectory)
                let noFrag = resolved.split(separator: "#", maxSplits: 1).first.map(String.init) ?? resolved
                let idx = hrefToSpineIndex[noFrag]
                let last = stack.removeLast()
                stack.append(EPUBTOCItem(id: last.id, title: last.title, href: resolved, spineIndex: idx, children: last.children))
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inNavLabel {
            currentText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        switch localName {
        case "text" where inNavLabel:
            if !stack.isEmpty {
                let title = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                let last = stack.removeLast()
                stack.append(EPUBTOCItem(id: last.id, title: title, href: last.href, spineIndex: last.spineIndex, children: last.children))
            }
        case "navLabel":
            inNavLabel = false
        case "navPoint":
            guard let completed = stack.popLast() else { return }
            if stack.isEmpty {
                rootItems.append(completed)
            } else {
                var parent = stack.removeLast()
                parent.children.append(completed)
                stack.append(parent)
            }
        default:
            break
        }
    }

    private func resolveHref(_ src: String, relativeTo dir: String) -> String {
        let decoded = src.removingPercentEncoding ?? src
        if dir.isEmpty { return decoded }
        return (dir as NSString).appendingPathComponent(decoded)
    }
}

private final class NavXHTMLParser: NSObject, XMLParserDelegate {
    private var inTOCNav = false
    private var liStack: [EPUBTOCItem] = []
    private var rootItems: [EPUBTOCItem] = []
    private var collectingAnchorText = false
    private var anchorText = ""
    private var anchorHref = ""
    private var navDepth = 0
    private let baseDirectory: String
    private let hrefToSpineIndex: [String: Int]

    init(baseHref: String, hrefToSpineIndex: [String: Int]) {
        self.baseDirectory = (baseHref as NSString).deletingLastPathComponent
        self.hrefToSpineIndex = hrefToSpineIndex
    }

    static func parse(data: Data, baseHref: String, hrefToSpineIndex: [String: Int]) -> [EPUBTOCItem] {
        let delegate = NavXHTMLParser(baseHref: baseHref, hrefToSpineIndex: hrefToSpineIndex)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.rootItems
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        if localName == "nav" {
            let epubType = attributeDict["epub:type"] ?? attributeDict["type"] ?? ""
            if epubType.contains("toc") || !inTOCNav {
                inTOCNav = true
                navDepth += 1
            } else if inTOCNav {
                navDepth += 1
            }
            return
        }

        guard inTOCNav else { return }

        switch localName {
        case "li":
            liStack.append(EPUBTOCItem(title: "", href: "", spineIndex: nil, children: []))
        case "a":
            collectingAnchorText = true
            anchorText = ""
            anchorHref = attributeDict["href"] ?? ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collectingAnchorText {
            anchorText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        if localName == "nav" && inTOCNav {
            navDepth -= 1
            if navDepth <= 0 {
                inTOCNav = false
            }
            return
        }

        guard inTOCNav else { return }

        switch localName {
        case "a":
            collectingAnchorText = false
            if !liStack.isEmpty {
                let title = anchorText.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolved = resolveHref(anchorHref, relativeTo: baseDirectory)
                let noFrag = resolved.split(separator: "#", maxSplits: 1).first.map(String.init) ?? resolved
                let idx = hrefToSpineIndex[noFrag]
                let last = liStack.removeLast()
                liStack.append(EPUBTOCItem(id: last.id, title: title, href: resolved, spineIndex: idx, children: last.children))
            }
        case "li":
            guard let completed = liStack.popLast() else { return }
            if liStack.isEmpty {
                if !completed.title.isEmpty {
                    rootItems.append(completed)
                }
            } else {
                var parent = liStack.removeLast()
                if !completed.title.isEmpty {
                    parent.children.append(completed)
                }
                liStack.append(parent)
            }
        default:
            break
        }
    }

    private func resolveHref(_ src: String, relativeTo dir: String) -> String {
        let decoded = src.removingPercentEncoding ?? src
        if dir.isEmpty { return decoded }
        return (dir as NSString).appendingPathComponent(decoded)
    }
}
