import CoreFoundation
import Foundation

enum TXTParserService {
    static func importTXT(from sourceURL: URL) throws -> EPUBImportResult {
        let didStartAccessing = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let data = try Data(contentsOf: sourceURL)
        let text = decodeText(from: data)
        let fileSize = Int64(data.count)
        let bookId = UUID()
        let relativeFolder = "Books/\(bookId.uuidString)"
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destinationURL = docsURL.appendingPathComponent(relativeFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: destinationURL, withIntermediateDirectories: true)

        let storedURL = destinationURL.appendingPathComponent("book.txt")
        try text.write(to: storedURL, atomically: true, encoding: .utf8)

        let title = sourceURL.deletingPathExtension().lastPathComponent
        let parsed = buildParsedTXT(text: text, title: title, rootDirectory: destinationURL, fileURL: storedURL)

        return EPUBImportResult(
            bookId: bookId,
            folderRelativePath: relativeFolder,
            fileSize: fileSize,
            parsed: parsed
        )
    }

    static func loadParsedTXT(from rootDirectory: URL, title: String) throws -> ParsedEPUB {
        let fileURL = rootDirectory.appendingPathComponent("book.txt")
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        return buildParsedTXT(text: text, title: title, rootDirectory: rootDirectory, fileURL: fileURL)
    }

    private static func buildParsedTXT(
        text: String,
        title: String,
        rootDirectory: URL,
        fileURL: URL
    ) -> ParsedEPUB {
        let lines = text.components(separatedBy: .newlines)
        let chapterPattern = #"^\s*(第[零一二三四五六七八九十百千万0-9]+[章回节卷集部篇].*|Chapter\s+[0-9]+.*)$"#
        let regex = try? NSRegularExpression(pattern: chapterPattern, options: [.caseInsensitive])

        var chapters: [EPUBChapter] = []
        var currentTitle = "序章 / 正文"
        var currentParagraphs: [String] = []

        func flushChapter() {
            let nonEmpty = currentParagraphs.filter { !$0.isEmpty }
            guard !nonEmpty.isEmpty else { return }
            let idx = chapters.count
            chapters.append(
                EPUBChapter(
                    id: "txt-\(idx)",
                    index: idx,
                    title: currentTitle,
                    href: "txt-\(idx)",
                    fileURL: fileURL,
                    paragraphs: nonEmpty
                )
            )
            currentParagraphs.removeAll()
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            let nsRange = NSRange(trimmed.startIndex..., in: trimmed)
            let isHeading = trimmed.count <= 45 && (regex?.firstMatch(in: trimmed, range: nsRange) != nil)
            if isHeading {
                flushChapter()
                currentTitle = trimmed
            } else {
                currentParagraphs.append(trimmed)
                if currentParagraphs.count >= 120 && chapters.isEmpty && currentTitle == "序章 / 正文" {
                    // Fallback chunking for novels without standard chapter headers
                    flushChapter()
                    currentTitle = "第 \(chapters.count + 1) 节"
                }
            }
        }
        flushChapter()

        if chapters.isEmpty {
            chapters.append(
                EPUBChapter(
                    id: "txt-0",
                    index: 0,
                    title: title,
                    href: "txt-0",
                    fileURL: fileURL,
                    paragraphs: ["（暂无文本内容）"]
                )
            )
        }

        let toc = chapters.map {
            EPUBTOCItem(id: $0.id, title: $0.title, href: $0.href, spineIndex: $0.index)
        }

        return ParsedEPUB(
            rootDirectory: rootDirectory,
            opfDirectory: rootDirectory,
            metadata: EPUBMetadata(title: title, author: "本地导入", description: "TXT 纯文本图书", language: "zh"),
            chapters: chapters,
            toc: toc
        )
    }

    private static func decodeText(from data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gbk = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return gbk
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        return String(decoding: data, as: UTF8.self)
    }
}
