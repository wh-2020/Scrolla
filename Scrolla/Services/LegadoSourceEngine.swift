import CoreFoundation
import Foundation
import JavaScriptCore

enum LegadoEngineError: LocalizedError {
    case invalidURL(String)
    case missingRule(String)
    case httpError(Int)
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .invalidURL(let u): "无效的书源地址：\(u)"
        case .missingRule(let r): "书源缺少解析规则：\(r)"
        case .httpError(let code): "书源请求失败 (HTTP \(code))"
        case .emptyContent: "未能解析到正文内容"
        }
    }
}

enum LegadoSourceEngine {
    /// Dedicated URLSession for reading/TOC so background search timeouts never block chapter loading.
    private static let readerSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    /// Dedicated URLSession for batch search with fast 8s timeout.
    private static let searchSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    // MARK: - Public API

    static func search(source: BookSourceSnapshot, key: String, page: Int = 1) async throws -> [LegadoSearchResult] {
        guard let rule = source.searchRule, let listRule = rule.bookList, !listRule.isEmpty else {
            throw LegadoEngineError.missingRule("ruleSearch.bookList")
        }
        let template = source.searchPath.isEmpty ? "/search?q={key}" : source.searchPath
        let (bodyString, finalURL) = try await performRequest(
            template: template,
            baseUrl: source.url,
            headerJSON: source.headerJSON,
            key: key,
            page: page,
            isSearch: true
        )

        let nodes = evaluateElements(rule: listRule, in: bodyString)
        return nodes.compactMap { node in
            let title = cleanText(evaluateString(rule: rule.name, in: node))
            guard !title.isEmpty else { return nil }
            let author = cleanText(evaluateString(rule: rule.author, in: node))
            let rawBookUrl = evaluateString(rule: rule.bookUrl, in: node).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedBookUrl = resolveURL(rawBookUrl, base: finalURL) ?? rawBookUrl
            guard resolvedBookUrl.hasPrefix("http://") || resolvedBookUrl.hasPrefix("https://") else { return nil }

            let rawCover = evaluateString(rule: rule.coverUrl, in: node).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedCover = rawCover.isEmpty ? nil : resolveURL(rawCover, base: finalURL)
            let intro = cleanText(evaluateString(rule: rule.intro, in: node))
            let kind = cleanText(evaluateString(rule: rule.kind, in: node))
            let lastChapter = cleanText(evaluateString(rule: rule.lastChapter, in: node))

            return LegadoSearchResult(
                id: "\(source.id.uuidString)-\(resolvedBookUrl)",
                sourceId: source.id,
                sourceName: source.name,
                title: title,
                author: author.isEmpty ? "未知作者" : author,
                intro: intro,
                kind: kind,
                lastChapter: lastChapter,
                bookUrl: resolvedBookUrl,
                coverUrl: resolvedCover
            )
        }
    }

    static func explore(source: BookSourceSnapshot, exploreUrl: String, page: Int = 1) async throws -> [LegadoSearchResult] {
        guard let rule = source.exploreRule, let listRule = rule.bookList, !listRule.isEmpty else {
            throw LegadoEngineError.missingRule("ruleExplore.bookList")
        }
        let (bodyString, finalURL) = try await performRequest(
            template: exploreUrl,
            baseUrl: source.url,
            headerJSON: source.headerJSON,
            key: "",
            page: page
        )
        let nodes = evaluateElements(rule: listRule, in: bodyString)
        return nodes.compactMap { node in
            let title = cleanText(evaluateString(rule: rule.name, in: node))
            guard !title.isEmpty else { return nil }
            let author = cleanText(evaluateString(rule: rule.author, in: node))
            let rawBookUrl = evaluateString(rule: rule.bookUrl, in: node).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedBookUrl = resolveURL(rawBookUrl, base: finalURL) ?? rawBookUrl
            guard resolvedBookUrl.hasPrefix("http://") || resolvedBookUrl.hasPrefix("https://") else { return nil }

            let rawCover = evaluateString(rule: rule.coverUrl, in: node).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedCover = rawCover.isEmpty ? nil : resolveURL(rawCover, base: finalURL)
            let intro = cleanText(evaluateString(rule: rule.intro, in: node))
            let kind = cleanText(evaluateString(rule: rule.kind, in: node))
            let lastChapter = cleanText(evaluateString(rule: rule.lastChapter, in: node))

            return LegadoSearchResult(
                id: "\(source.id.uuidString)-\(resolvedBookUrl)",
                sourceId: source.id,
                sourceName: source.name,
                title: title,
                author: author.isEmpty ? "未知作者" : author,
                intro: intro,
                kind: kind,
                lastChapter: lastChapter,
                bookUrl: resolvedBookUrl,
                coverUrl: resolvedCover
            )
        }
    }

    static func fetchBookInfo(source: BookSourceSnapshot, bookUrl: String, fallbackTitle: String = "", fallbackAuthor: String = "") async throws -> LegadoBookInfo {
        let (bodyString, finalURL) = try await performRequest(
            template: bookUrl,
            baseUrl: source.url,
            headerJSON: source.headerJSON,
            key: "",
            page: 1
        )
        let rule = source.bookInfoRule
        let root = EvalContext(html: bodyString)

        let title = cleanText(evaluateString(rule: rule?.name, in: root))
        let author = cleanText(evaluateString(rule: rule?.author, in: root))
        let intro = cleanText(evaluateString(rule: rule?.intro, in: root))
        let kind = cleanText(evaluateString(rule: rule?.kind, in: root))
        let lastChapter = cleanText(evaluateString(rule: rule?.lastChapter, in: root))
        let rawCover = evaluateString(rule: rule?.coverUrl, in: root).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawToc = evaluateString(rule: rule?.tocUrl, in: root).trimmingCharacters(in: .whitespacesAndNewlines)

        return LegadoBookInfo(
            title: title.isEmpty ? fallbackTitle : title,
            author: author.isEmpty ? (fallbackAuthor.isEmpty ? "未知作者" : fallbackAuthor) : author,
            intro: intro,
            kind: kind,
            lastChapter: lastChapter,
            coverUrl: rawCover.isEmpty ? nil : resolveURL(rawCover, base: finalURL),
            tocUrl: rawToc.isEmpty ? finalURL : (resolveURL(rawToc, base: finalURL) ?? finalURL)
        )
    }

    static func fetchTOC(source: BookSourceSnapshot, tocUrl: String) async throws -> [LegadoChapterItem] {
        guard let rule = source.tocRule, var listRule = rule.chapterList, !listRule.isEmpty else {
            throw LegadoEngineError.missingRule("ruleToc.chapterList")
        }

        let shouldReverse = listRule.hasPrefix("-")
        if listRule.hasPrefix("-") || listRule.hasPrefix("+") {
            listRule = String(listRule.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var allChapters: [LegadoChapterItem] = []
        var visitedUrls: Set<String> = []
        var currentUrl: String? = tocUrl
        var pageGuard = 0

        while let urlToFetch = currentUrl, !visitedUrls.contains(urlToFetch), pageGuard < 15 {
            visitedUrls.insert(urlToFetch)
            pageGuard += 1

            let (bodyString, finalURL) = try await performRequest(
                template: urlToFetch,
                baseUrl: source.url,
                headerJSON: source.headerJSON,
                key: "",
                page: pageGuard
            )

            let nodes = evaluateElements(rule: listRule, in: bodyString)
            for node in nodes {
                let name = cleanText(evaluateString(rule: rule.chapterName, in: node))
                let rawHref = evaluateString(rule: rule.chapterUrl, in: node).trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedHref = resolveURL(rawHref, base: finalURL) ?? rawHref
                guard !name.isEmpty, !resolvedHref.isEmpty else { continue }
                let idx = allChapters.count
                allChapters.append(
                    LegadoChapterItem(
                        id: "\(idx)-\(resolvedHref)",
                        index: idx,
                        title: name,
                        url: resolvedHref
                    )
                )
            }

            if let nextRule = rule.nextTocUrl, !nextRule.isEmpty {
                let nextRaw = evaluateString(rule: nextRule, in: EvalContext(html: bodyString)).trimmingCharacters(in: .whitespacesAndNewlines)
                let nextResolved = nextRaw.isEmpty ? nil : resolveURL(nextRaw, base: finalURL)
                currentUrl = (nextResolved != finalURL) ? nextResolved : nil
            } else {
                currentUrl = nil
            }
        }

        if shouldReverse && allChapters.count > 1 {
            allChapters = allChapters.reversed().enumerated().map { newIdx, item in
                LegadoChapterItem(id: "\(newIdx)-\(item.url)", index: newIdx, title: item.title, url: item.url)
            }
        }

        return normalizeTOCOrder(allChapters)
    }

    /// Detects and fixes TOCs where a "Latest Chapters" block (e.g. 306, 305, 304 ... with occasional unnumbered notices)
    /// was scraped above Chapter 1, 2, 3..., or where the entire TOC was returned in reverse order without a `-` rule prefix.
    static func normalizeTOCOrder(_ chapters: [LegadoChapterItem]) -> [LegadoChapterItem] {
        guard chapters.count >= 6 else { return chapters }

        let numbered: [(idx: Int, num: Int)] = chapters.enumerated().compactMap { idx, ch in
            guard let n = extractChapterNumber(from: ch.title) else { return nil }
            return (idx, n)
        }
        guard numbered.count >= 4 else { return chapters }

        // Case 1: Descending "latest chapters" block at top, followed by ascending Chapter 1, 2, 3...
        let scanLimit = min(60, numbered.count - 3)
        if scanLimit >= 1 {
            let firstNum = numbered[0].num
            for p in 1..<scanLimit {
                let prevNum = numbered[p - 1].num
                let a = numbered[p].num
                let b = numbered[p + 1].num
                let c = numbered[p + 2].num
                if a < prevNum && a < firstNum && a < b && b < c {
                    let splitIdx = numbered[p].idx
                    let prefixItems = Array(chapters[0..<splitIdx])
                    let bodyItems = Array(chapters[splitIdx...])
                    let bodyURLs = Set(bodyItems.map(\.url))
                    let bodyTitles = Set(bodyItems.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) })

                    let nonDuplicatePrefix = prefixItems.filter { item in
                        !bodyURLs.contains(item.url)
                            && !bodyTitles.contains(item.title.trimmingCharacters(in: .whitespacesAndNewlines))
                    }

                    let merged = bodyItems + nonDuplicatePrefix.reversed()
                    return merged.enumerated().map { idx, item in
                        LegadoChapterItem(id: "\(idx)-\(item.url)", index: idx, title: item.title, url: item.url)
                    }
                }
            }
        }

        // Case 2: Entire TOC is descending (e.g. 306, 305, 304 ... 3, 2, 1)
        if numbered.count >= 6,
           let head = numbered.first?.num,
           let tail = numbered.last?.num,
           head > tail {
            var descPairs = 0
            var totalPairs = 0
            for i in 0..<min(10, numbered.count - 1) {
                totalPairs += 1
                if numbered[i].num > numbered[i + 1].num { descPairs += 1 }
            }
            if totalPairs >= 3 && descPairs * 4 >= totalPairs * 3 {
                return chapters.reversed().enumerated().map { idx, item in
                    LegadoChapterItem(id: "\(idx)-\(item.url)", index: idx, title: item.title, url: item.url)
                }
            }
        }

        return chapters
    }

    private static func extractChapterNumber(from title: String) -> Int? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Match Arabic digits in "第123章" / "第123 " or leading "123." / "123、"
        let ns = trimmed as NSString
        if let regex = Self.arabicChapterNumRegex,
           let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
            for group in 1...2 {
                let r = match.range(at: group)
                if r.location != NSNotFound, let val = Int(ns.substring(with: r)) {
                    return val
                }
            }
        }

        // Fallback: Chinese numerals (lowercase & uppercase) in "第三百零四章" / "第三百零四" / "第叁佰零肆"
        if let regex = Self.chineseChapterNumRegex,
           let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
            let r = match.range(at: 1)
            if r.location != NSNotFound {
                return parseChineseNumber(ns.substring(with: r))
            }
        }
        return nil
    }

    private static func parseChineseNumber(_ str: String) -> Int? {
        let digits: [Character: Int] = [
            "零": 0, "〇": 0,
            "一": 1, "壹": 1,
            "二": 2, "两": 2, "贰": 2,
            "三": 3, "叁": 3,
            "四": 4, "肆": 4,
            "五": 5, "伍": 5,
            "六": 6, "陆": 6,
            "七": 7, "柒": 7,
            "八": 8, "捌": 8,
            "九": 9, "玖": 9
        ]
        let units: [Character: Int] = [
            "十": 10, "拾": 10,
            "百": 100, "佰": 100,
            "千": 1000, "仟": 1000,
            "万": 10000, "萬": 10000
        ]
        var total = 0
        var section = 0
        var current = 0
        for ch in str {
            if let d = digits[ch] {
                current = d
            } else if let u = units[ch] {
                if u == 10000 {
                    section = (section + current) * u
                    total += section
                    section = 0
                } else {
                    if current == 0 && u == 10 { current = 1 }
                    section += current * u
                }
                current = 0
            } else {
                return nil
            }
        }
        let result = total + section + current
        return result > 0 ? result : nil
    }

    static func fetchChapterContent(source: BookSourceSnapshot, chapterUrl: String) async throws -> [String] {
        guard let rule = source.contentRule, let contentRule = rule.content, !contentRule.isEmpty else {
            throw LegadoEngineError.missingRule("ruleContent.content")
        }

        var combinedParagraphs: [String] = []
        var visitedUrls: Set<String> = []
        var currentUrl: String? = chapterUrl
        var pageGuard = 0

        while let urlToFetch = currentUrl, !visitedUrls.contains(urlToFetch), pageGuard < 6 {
            visitedUrls.insert(urlToFetch)
            pageGuard += 1

            let (bodyString, finalURL) = try await performRequest(
                template: urlToFetch,
                baseUrl: source.url,
                headerJSON: source.headerJSON,
                key: "",
                page: pageGuard
            )

            let root = EvalContext(html: bodyString)
            var rawText = evaluateString(rule: contentRule, in: root)
            if let replaceRegex = rule.replaceRegex, !replaceRegex.isEmpty {
                rawText = applyLegadoReplaceRegex(replaceRegex, to: rawText)
            }

            let paragraphs = splitIntoParagraphs(rawText)
            combinedParagraphs.append(contentsOf: paragraphs)

            if let nextRule = rule.nextContentUrl, !nextRule.isEmpty {
                let nextRaw = evaluateString(rule: nextRule, in: root).trimmingCharacters(in: .whitespacesAndNewlines)
                let nextResolved = nextRaw.isEmpty ? nil : resolveURL(nextRaw, base: finalURL)
                currentUrl = (nextResolved != finalURL) ? nextResolved : nil
            } else {
                currentUrl = nil
            }
        }

        if combinedParagraphs.isEmpty {
            throw LegadoEngineError.emptyContent
        }
        return combinedParagraphs
    }

    static func testSource(_ source: BookSourceSnapshot, keyword: String = "斗罗") async -> (latencyMs: Int, count: Int, error: String?) {
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let results = try await search(source: source, key: keyword, page: 1)
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            return (ms, results.count, nil)
        } catch {
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            return (ms, 0, error.localizedDescription)
        }
    }

    // MARK: - HTTP Request & Charset Decoding

    struct RequestOptions: Decodable {
        var method: String?
        var body: String?
        var headers: [String: String]?
        var charset: String?
    }

    static func performRequest(
        template: String,
        baseUrl: String,
        headerJSON: String,
        key: String,
        page: Int,
        isSearch: Bool = false
    ) async throws -> (String, String) {
        var urlPart = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if urlPart.hasPrefix("@js:") || urlPart.contains("<js>") {
            urlPart = evaluateJSBlock(urlPart, result: "", key: key, page: page, baseUrl: baseUrl)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var options: RequestOptions?

        if let commaBraceRange = urlPart.range(of: ",{") {
            let jsonPart = String(urlPart[urlPart.index(after: commaBraceRange.lowerBound)...])
            urlPart = String(urlPart[..<commaBraceRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = jsonPart.data(using: .utf8) {
                options = try? JSONDecoder().decode(RequestOptions.self, from: data)
            }
        }

        let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        urlPart = urlPart
            .replacingOccurrences(of: "{{key}}", with: encodedKey)
            .replacingOccurrences(of: "{key}", with: encodedKey)
            .replacingOccurrences(of: "{{page}}", with: "\(page)")
            .replacingOccurrences(of: "{page}", with: "\(page)")

        guard let resolved = resolveURL(urlPart, base: baseUrl), let url = URL(string: resolved) else {
            throw LegadoEngineError.invalidURL(urlPart)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = isSearch ? 8 : 12
        request.httpMethod = (options?.method ?? "GET").uppercased()
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        if !headerJSON.isEmpty,
           let data = headerJSON.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            for (k, v) in dict {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
        if let optHeaders = options?.headers {
            for (k, v) in optHeaders {
                request.setValue(v, forHTTPHeaderField: k)
            }
        }
        if let bodyTemplate = options?.body, !bodyTemplate.isEmpty {
            let bodyStr = bodyTemplate
                .replacingOccurrences(of: "{{key}}", with: key)
                .replacingOccurrences(of: "{key}", with: key)
                .replacingOccurrences(of: "{{page}}", with: "\(page)")
                .replacingOccurrences(of: "{page}", with: "\(page)")
            request.httpBody = bodyStr.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            }
        }

        let session = isSearch ? searchSession : readerSession
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw LegadoEngineError.httpError(http.statusCode)
        }
        let finalURL = response.url?.absoluteString ?? resolved
        let text = decodeResponseData(data, explicitCharset: options?.charset)
        return (text, finalURL)
    }

    static func resolveURL(_ raw: String, base: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        let cleanBase = base.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#+$", with: "", options: .regularExpression)
        if trimmed.hasPrefix("//"), let baseURL = URL(string: cleanBase), let scheme = baseURL.scheme {
            return "\(scheme):\(trimmed)"
        }
        if let baseURL = URL(string: cleanBase), let resolved = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL {
            return resolved.absoluteString
        }
        return nil
    }

    private static func decodeResponseData(_ data: Data, explicitCharset: String?) -> String {
        if let charset = explicitCharset?.lowercased(), charset.contains("gb") {
            let cfEnc = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
            if let str = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                return str
            }
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            // Check meta charset hint if utf8 looks fine
            if utf8.lowercased().contains("charset=gb") || utf8.lowercased().contains("charset=\"gb") {
                let cfEnc = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
                let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
                if let gb = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                    return gb
                }
            }
            return utf8
        }
        let cfEnc = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
        return String(data: data, encoding: String.Encoding(rawValue: nsEnc))
            ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - Rule Evaluation Engine

    struct EvalContext {
        let htmlNode: HTMLNode?
        let jsonValue: Any?
        let rawText: String

        init(html: String) {
            let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
               let data = trimmed.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) {
                self.jsonValue = json
                self.htmlNode = nil
            } else {
                self.jsonValue = nil
                self.htmlNode = HTMLParser.parse(html)
            }
            self.rawText = html
        }

        init(node: HTMLNode) {
            self.htmlNode = node
            self.jsonValue = nil
            self.rawText = node.innerHTML
        }

        init(json: Any) {
            self.jsonValue = json
            self.htmlNode = nil
            if let str = json as? String {
                self.rawText = str
            } else if let num = json as? NSNumber {
                self.rawText = num.stringValue
            } else {
                self.rawText = "\(json)"
            }
        }
    }

    static func evaluateElements(rule: String, in rawBody: String) -> [EvalContext] {
        let ctx = EvalContext(html: rawBody)
        let alternatives = rule.components(separatedBy: "||")
        for alt in alternatives {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let result = evaluateElementChain(trimmed, in: ctx)
            if !result.isEmpty {
                return result
            }
        }
        return []
    }

    static func evaluateString(rule: String?, in ctx: EvalContext) -> String {
        guard let rule, !rule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        let alternatives = rule.components(separatedBy: "||")
        for alt in alternatives {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // Handle @js: or <js>...</js>
            if trimmed.contains("@js:") || trimmed.contains("<js>") {
                let evaluated = evaluateRuleWithJS(trimmed, in: ctx)
                if !evaluated.isEmpty { return evaluated }
                continue
            }

            let parts = trimmed.components(separatedBy: "&&")
            var combined: [String] = []
            for part in parts {
                let p = part.trimmingCharacters(in: .whitespacesAndNewlines)
                let val: String
                if p.contains("{{") && p.contains("}}") {
                    val = interpolateTemplate(p, in: ctx)
                } else {
                    val = evaluateSingleStringRule(p, in: ctx)
                }
                if !val.isEmpty {
                    combined.append(val)
                }
            }
            let joined = combined.joined(separator: "\n")
            if !joined.isEmpty {
                return joined
            }
        }
        return ""
    }

    private static func evaluateElementChain(_ rule: String, in ctx: EvalContext) -> [EvalContext] {
        if rule.hasPrefix("@js:") || rule.contains("<js>") {
            let jsOut = evaluateJSBlock(rule, result: ctx.rawText, key: "", page: 1, baseUrl: "")
            let subCtx = EvalContext(html: jsOut)
            if let arr = subCtx.jsonValue as? [Any] {
                return arr.map { EvalContext(json: $0) }
            }
            return []
        }

        let (cleanRule, _) = splitInlineRegex(rule)
        if cleanRule.hasPrefix("$.") || cleanRule.hasPrefix("@json:") {
            let path = cleanRule.hasPrefix("@json:") ? String(cleanRule.dropFirst(6)) : cleanRule
            guard let json = ctx.jsonValue else { return [] }
            let items = evaluateJSONPathList(path, in: json)
            return items.map { EvalContext(json: $0) }
        }

        // Bare JSON key path (e.g. "data.books") when context is JSON
        if let json = ctx.jsonValue, !cleanRule.hasPrefix("@css:") {
            let items = evaluateJSONPathList(cleanRule, in: json)
            if !items.isEmpty {
                return items.map { EvalContext(json: $0) }
            }
        }

        guard let root = ctx.htmlNode else { return [] }
        if cleanRule.hasPrefix("@css:") {
            let selector = String(cleanRule.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            return root.querySelectorAll(selector).map { EvalContext(node: $0) }
        }

        let steps = cleanRule.components(separatedBy: "@")
        var currentNodes = [root]
        for step in steps where !step.isEmpty {
            var nextNodes: [HTMLNode] = []
            for node in currentNodes {
                nextNodes.append(contentsOf: selectLegadoStep(step, in: node))
            }
            currentNodes = nextNodes
        }
        return currentNodes.map { EvalContext(node: $0) }
    }

    private static func evaluateSingleStringRule(_ rule: String, in ctx: EvalContext) -> String {
        let (cleanRule, regexReplace) = splitInlineRegex(rule)
        var output = ""

        if cleanRule.hasPrefix("$.") || cleanRule.hasPrefix("@json:") {
            let path = cleanRule.hasPrefix("@json:") ? String(cleanRule.dropFirst(6)) : cleanRule
            if let json = ctx.jsonValue {
                let items = evaluateJSONPathList(path, in: json)
                output = items.map { stringFromJSON($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
            }
        } else if let json = ctx.jsonValue, !cleanRule.hasPrefix("@css:") {
            // Bare JSON key path (e.g. "original_author", "book_name")
            let items = evaluateJSONPathList(cleanRule, in: json)
            output = items.map { stringFromJSON($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        } else if cleanRule.hasPrefix("@css:") {
            let selector = String(cleanRule.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let root = ctx.htmlNode {
                let parts = selector.components(separatedBy: "@")
                let cssSel = parts[0]
                let nodes = root.querySelectorAll(cssSel)
                if parts.count > 1 {
                    let attr = parts[1]
                    output = nodes.map { extractTerminal($0, token: attr) }.filter { !$0.isEmpty }.joined(separator: "\n")
                } else {
                    output = nodes.map(\.textContent).filter { !$0.isEmpty }.joined(separator: "\n")
                }
            }
        } else if let root = ctx.htmlNode {
            let steps = cleanRule.components(separatedBy: "@")
            if steps.count == 1 {
                output = extractTerminal(root, token: steps[0])
            } else {
                var currentNodes = [root]
                for step in steps.dropLast() where !step.isEmpty {
                    var next: [HTMLNode] = []
                    for n in currentNodes {
                        next.append(contentsOf: selectLegadoStep(step, in: n))
                    }
                    currentNodes = next
                }
                let terminal = steps.last ?? "text"
                output = currentNodes.map { extractTerminal($0, token: terminal) }.filter { !$0.isEmpty }.joined(separator: "\n")
            }
        } else {
            output = ctx.rawText
        }

        if let (pattern, replacement) = regexReplace {
            output = applyRegex(pattern: pattern, replacement: replacement, to: output)
        }
        return output
    }

    private static func selectLegadoStep(_ step: String, in node: HTMLNode) -> [HTMLNode] {
        var trimmed = step.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [node] }

        // Extract optional Legado trailing index/slice: e.g. ".author.0", "li.1", "a.-1", "span.3:7:-1", "a!0"
        var indexSpec: String?
        var excludeSpec: String?
        if let bangIdx = trimmed.lastIndex(of: "!") {
            let after = String(trimmed[trimmed.index(after: bangIdx)...])
            if after.allSatisfy({ $0.isNumber || $0 == ":" || $0 == "-" || $0 == "," }) {
                excludeSpec = after
                trimmed = String(trimmed[..<bangIdx])
            }
        }

        // Check if CSS-like selector (contains space, >, [, #, or starts with .)
        if trimmed.contains(" ") || trimmed.contains(">") || trimmed.contains("[") || trimmed.hasPrefix(".") || trimmed.hasPrefix("#") {
            var cssSelector = trimmed
            if let dotIdx = cssSelector.lastIndex(of: ".") {
                let suffix = String(cssSelector[cssSelector.index(after: dotIdx)...])
                if isLegadoIndexToken(suffix) {
                    indexSpec = suffix
                    cssSelector = String(cssSelector[..<dotIdx])
                }
            }
            var matched = node.querySelectorAll(cssSelector)
            matched = applyIndexFilter(matched, indexSpec: indexSpec, excludeSpec: excludeSpec)
            return matched
        }

        // Legado format: class.name.0 / id.name / tag.li.0 / children / li.1
        let dotParts = trimmed.components(separatedBy: ".")
        let kind = dotParts[0]

        var matched: [HTMLNode] = []
        switch kind {
        case "class":
            let clsName = dotParts.count > 1 ? dotParts[1] : ""
            if dotParts.count > 2 { indexSpec = dotParts[2] }
            matched = node.findAll { $0.classList.contains(clsName) }
        case "id":
            let idName = dotParts.count > 1 ? dotParts[1] : ""
            if dotParts.count > 2 { indexSpec = dotParts[2] }
            matched = node.findAll { $0.attributes["id"] == idName }
        case "tag":
            let tagName = (dotParts.count > 1 ? dotParts[1] : "").lowercased()
            if dotParts.count > 2 { indexSpec = dotParts[2] }
            matched = node.findAll { $0.tag == tagName }
        case "children":
            if dotParts.count > 1 { indexSpec = dotParts[1] }
            matched = node.children
        case "text":
            let needle = dotParts.count > 1 ? dotParts[1] : ""
            if dotParts.count > 2 { indexSpec = dotParts[2] }
            matched = node.findAll { $0.ownText.contains(needle) || $0.textContent.contains(needle) }
        default:
            if dotParts.count > 1, isLegadoIndexToken(dotParts.last ?? "") {
                indexSpec = dotParts.last
                let selector = dotParts.dropLast().joined(separator: ".")
                matched = node.querySelectorAll(selector)
            } else {
                matched = node.querySelectorAll(trimmed)
            }
        }

        return applyIndexFilter(matched, indexSpec: indexSpec, excludeSpec: excludeSpec)
    }

    private static func isLegadoIndexToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        if Int(token) != nil { return true }
        if token.contains(":") {
            let parts = token.components(separatedBy: ":")
            return parts.allSatisfy { $0.isEmpty || Int($0) != nil }
        }
        return false
    }

    private static func applyIndexFilter(_ nodes: [HTMLNode], indexSpec: String?, excludeSpec: String?) -> [HTMLNode] {
        var result = nodes
        if let ex = excludeSpec, let idx = Int(ex) {
            let resolved = idx < 0 ? result.count + idx : idx
            if result.indices.contains(resolved) {
                result.remove(at: resolved)
            }
        }
        if let spec = indexSpec {
            if let idx = Int(spec) {
                let resolved = idx < 0 ? result.count + idx : idx
                return result.indices.contains(resolved) ? [result[resolved]] : []
            }
            if spec.contains(":") {
                let parts = spec.components(separatedBy: ":")
                let startRaw = parts.indices.contains(0) ? Int(parts[0]) : nil
                let endRaw = parts.indices.contains(1) ? Int(parts[1]) : nil
                let count = result.count
                guard count > 0 else { return [] }
                let start = max(0, (startRaw ?? 0) < 0 ? count + (startRaw ?? 0) : (startRaw ?? 0))
                let end = min(count - 1, (endRaw ?? (count - 1)) < 0 ? count + (endRaw ?? 0) : (endRaw ?? (count - 1)))
                if start <= end, result.indices.contains(start), result.indices.contains(end) {
                    return Array(result[start...end])
                }
                return []
            }
        }
        return result
    }

    private static func interpolateTemplate(_ template: String, in ctx: EvalContext) -> String {
        var result = template
        while let open = result.range(of: "{{"),
              let close = result[open.upperBound...].range(of: "}}") {
            let expr = String(result[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = evaluateSingleStringRule(expr, in: ctx)
            result.replaceSubrange(open.lowerBound..<close.upperBound, with: replacement)
        }
        return result
    }

    private static func evaluateRuleWithJS(_ rule: String, in ctx: EvalContext) -> String {
        if let jsRange = rule.range(of: "@js:") {
            let prefixRule = String(rule[..<jsRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let jsCode = String(rule[jsRange.upperBound...])
            let intermediate = prefixRule.isEmpty ? ctx.rawText : evaluateSingleStringRule(prefixRule, in: ctx)
            return evaluateJSBlock(jsCode, result: intermediate, key: "", page: 1, baseUrl: "")
        }
        if let start = rule.range(of: "<js>"), let end = rule.range(of: "</js>") {
            let before = String(rule[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let jsCode = String(rule[start.upperBound..<end.lowerBound])
            let after = String(rule[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let intermediate = before.isEmpty ? ctx.rawText : evaluateSingleStringRule(before, in: ctx)
            let jsOut = evaluateJSBlock(jsCode, result: intermediate, key: "", page: 1, baseUrl: "")
            if after.isEmpty { return jsOut }
            return evaluateSingleStringRule(after, in: EvalContext(html: jsOut))
        }
        return ""
    }

    private static func evaluateJSBlock(
        _ rawScript: String,
        result: String,
        key: String,
        page: Int,
        baseUrl: String
    ) -> String {
        var script = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
        if script.hasPrefix("@js:") {
            script = String(script.dropFirst(4))
        } else if let s = script.range(of: "<js>"), let e = script.range(of: "</js>") {
            script = String(script[s.upperBound..<e.lowerBound])
        }

        guard let jsCtx = JSContext() else { return result }
        jsCtx.setObject(result, forKeyedSubscript: "result" as NSString)
        jsCtx.setObject(key, forKeyedSubscript: "key" as NSString)
        jsCtx.setObject(page, forKeyedSubscript: "page" as NSString)
        jsCtx.setObject(baseUrl, forKeyedSubscript: "baseUrl" as NSString)

        let javaHelper = LegadoJSBridge(baseUrl: baseUrl)
        jsCtx.setObject(javaHelper, forKeyedSubscript: "java" as NSString)

        // Wrap script in IIFE if it contains explicit `return`, otherwise evaluate directly
        let wrapped = script.contains("return ") ? "(function(){\n\(script)\n})()" : script
        if let val = jsCtx.evaluateScript(wrapped), !val.isUndefined, !val.isNull {
            return val.toString() ?? ""
        }
        return ""
    }

    private static func extractTerminal(_ node: HTMLNode, token: String) -> String {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        switch t {
        case "text", "all":
            return node.textContent
        case "textNodes":
            return node.textNodesJoined
        case "ownText":
            return node.ownText
        case "html":
            return node.innerHTML
        case "href", "src", "data-original", "data-src", "title", "alt", "content", "value":
            return node.attributes[t] ?? ""
        default:
            if t.hasPrefix("attr(") && t.hasSuffix(")") {
                let attrName = String(t.dropFirst(5).dropLast())
                return node.attributes[attrName] ?? ""
            }
            // If it's a sub-selector like "a.href" or "tag.a@text"
            if t.contains(".") {
                let sub = selectLegadoStep(t, in: node)
                return sub.map(\.textContent).joined(separator: "\n")
            }
            if let attrVal = node.attributes[t] {
                return attrVal
            }
            return node.querySelectorAll(t).map(\.textContent).joined(separator: "\n")
        }
    }

    // MARK: - Regex & Text Helpers

    private static func splitInlineRegex(_ rule: String) -> (String, (String, String)?) {
        let parts = rule.components(separatedBy: "##")
        guard parts.count >= 2 else { return (rule, nil) }
        let cleanRule = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = parts[1]
        let replacement = parts.count >= 3 ? parts[2] : ""
        return (cleanRule, (pattern, replacement))
    }

    nonisolated(unsafe) private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let cache = NSCache<NSString, NSRegularExpression>()
        cache.countLimit = 128
        return cache
    }()

    private static let entityRegex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#)
    private static let arabicChapterNumRegex = try? NSRegularExpression(pattern: #"(?:第\s*(\d{1,6})\s*(?:[章话节回卷]|(?=\s|$))|^(\d{1,6})[\s\.、:：\-])"#)
    private static let chineseChapterNumRegex = try? NSRegularExpression(pattern: #"第\s*([零一二三四五六七八九十百千万两〇壹贰叁肆伍陆柒捌玖拾佰仟萬]+)\s*(?:[章话节回卷]|(?=\s|$))"#)

    static func applyRegex(pattern: String, replacement: String, to text: String) -> String {
        guard !pattern.isEmpty else { return text }
        let cacheKey = pattern as NSString
        let regex: NSRegularExpression
        if let cached = regexCache.object(forKey: cacheKey) {
            regex = cached
        } else if let compiled = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) {
            regexCache.setObject(compiled, forKey: cacheKey)
            regex = compiled
        } else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }

    private static func applyLegadoReplaceRegex(_ spec: String, to text: String) -> String {
        var result = text
        let lines = spec.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("##") {
                let parts = trimmed.dropFirst(2).components(separatedBy: "##")
                let pattern = parts.first ?? ""
                let replacement = parts.count > 1 ? parts[1] : ""
                result = applyRegex(pattern: pattern, replacement: replacement, to: result)
            } else {
                let parts = trimmed.components(separatedBy: "##")
                if parts.count >= 2 {
                    result = applyRegex(pattern: parts[0], replacement: parts[1], to: result)
                } else {
                    result = applyRegex(pattern: trimmed, replacement: "", to: result)
                }
            }
        }
        return result
    }

    static func splitIntoParagraphs(_ raw: String) -> [String] {
        // Strip HTML comments, scripts, styles, and normalize block/line tags to newlines
        var normalized = raw
            .replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?is)<script[^>]*>[\s\S]*?</script>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?is)<style[^>]*>[\s\S]*?</style>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</?(p|div|li|h[1-6]|blockquote)[^>]*>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        normalized = decodeHTMLEntities(normalized)

        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{3000}\u{00A0}"))
        // Split inline full-width double-space indents (\u{3000}\u{3000}) or 3+ ASCII space indents if a site didn't use <br>/<p>
        normalized = normalized
            .replacingOccurrences(of: #"\u{3000}{2,}"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{3,}"#, with: "\n", options: .regularExpression)
        let lines = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line in
                line.trimmingCharacters(in: trimSet)
                    .replacingOccurrences(of: #"[\t ]{2,}"#, with: " ", options: .regularExpression)
            }
            .filter { !$0.isEmpty }
        return reformatParagraphs(lines)
    }

    /// Automatically splits abnormally long unformatted blocks (>260 chars) at Chinese sentence/dialogue boundaries
    /// so both reading typography and cloud TTS segmentation work reliably without manual cleanup.
    static func reformatParagraphs(_ paragraphs: [String], maxLength: Int = 260) -> [String] {
        var result: [String] = []
        let sentenceEnders: Set<Character> = ["。", "！", "？", "…", "!", "?"]
        let closingQuotes: Set<Character> = ["”", "」", "』", "\"", "’"]
        let openingQuotes: Set<Character> = ["“", "「", "『", "\""]

        for para in paragraphs {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if trimmed.count <= maxLength {
                result.append(trimmed)
                continue
            }

            let chars = Array(trimmed)
            var current = ""
            var i = 0
            while i < chars.count {
                let ch = chars[i]
                current.append(ch)

                if sentenceEnders.contains(ch) {
                    // Consume trailing ellipsis or closing quote belonging to this sentence
                    while i + 1 < chars.count,
                          sentenceEnders.contains(chars[i + 1]) || closingQuotes.contains(chars[i + 1]) {
                        i += 1
                        current.append(chars[i])
                    }
                    let nextChar: Character? = (i + 1 < chars.count) ? chars[i + 1] : nil
                    let nextIsOpeningQuote = nextChar.map { openingQuotes.contains($0) } ?? false
                    let threshold = nextIsOpeningQuote ? 40 : 90
                    if current.count >= threshold {
                        let flushed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !flushed.isEmpty {
                            result.append(flushed)
                        }
                        current = ""
                    }
                }
                i += 1
            }

            let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                result.append(tail)
            }
        }
        return result
    }

    private static func cleanText(_ raw: String) -> String {
        decodeHTMLEntities(raw)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHTMLEntities(_ str: String) -> String {
        var s = str
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&emsp;", with: " ")
            .replacingOccurrences(of: "&ensp;", with: " ")
            .replacingOccurrences(of: "&thinsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&rsquo;", with: "’")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")

        // Decode numeric entities &#12288; / &#x3000;
        if s.contains("&#"),
           let regex = Self.entityRegex {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let codeStr = ns.substring(with: match.range(at: 1))
                let codePoint: UInt32? = codeStr.lowercased().hasPrefix("x")
                    ? UInt32(codeStr.dropFirst(), radix: 16)
                    : UInt32(codeStr, radix: 10)
                if let cp = codePoint, let scalar = UnicodeScalar(cp) {
                    s = (s as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return s
    }

    // MARK: - JSONPath Helper

    private static func evaluateJSONPathList(_ path: String, in root: Any) -> [Any] {
        var current: [Any] = [root]
        var cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("$.") { cleaned = String(cleaned.dropFirst(2)) }
        else if cleaned.hasPrefix("$") { cleaned = String(cleaned.dropFirst(1)) }

        let tokens = cleaned.components(separatedBy: ".").filter { !$0.isEmpty }
        for token in tokens {
            var next: [Any] = []
            var key = token
            var arrayIndex: Int?
            var expandAll = false

            if let open = token.firstIndex(of: "["), let close = token.firstIndex(of: "]"), open < close {
                key = String(token[..<open])
                let inner = String(token[token.index(after: open)..<close])
                if inner == "*" {
                    expandAll = true
                } else if let idx = Int(inner) {
                    arrayIndex = idx
                }
            }

            for item in current {
                if !key.isEmpty, let dict = item as? [String: Any], let val = dict[key] {
                    if expandAll, let arr = val as? [Any] {
                        next.append(contentsOf: arr)
                    } else if let idx = arrayIndex, let arr = val as? [Any], arr.indices.contains(idx) {
                        next.append(arr[idx])
                    } else if !expandAll && arrayIndex == nil {
                        if let arr = val as? [Any] {
                            next.append(contentsOf: arr)
                        } else {
                            next.append(val)
                        }
                    }
                } else if key.isEmpty, let arr = item as? [Any] {
                    if expandAll {
                        next.append(contentsOf: arr)
                    } else if let idx = arrayIndex, arr.indices.contains(idx) {
                        next.append(arr[idx])
                    }
                }
            }
            current = next
        }
        return current
    }

    private static func stringFromJSON(_ value: Any) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }
}

// MARK: - Lightweight Pure-Swift HTML DOM Parser

enum HTMLContentItem {
    case text(String)
    case element(HTMLNode)
}

final class HTMLNode {
    let tag: String
    var attributes: [String: String]
    var children: [HTMLNode] = []
    var orderedContents: [HTMLContentItem] = []
    weak var parent: HTMLNode?

    var classList: Set<String> {
        guard let cls = attributes["class"] else { return [] }
        return Set(cls.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }

    init(tag: String, attributes: [String: String] = [:]) {
        self.tag = tag.lowercased()
        self.attributes = attributes
    }

    func appendText(_ text: String) {
        orderedContents.append(.text(text))
    }

    func appendChild(_ child: HTMLNode) {
        children.append(child)
        orderedContents.append(.element(child))
        child.parent = self
    }

    var ownText: String {
        orderedContents.compactMap {
            if case .text(let s) = $0 { return s }
            return nil
        }
        .joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var textNodesJoined: String {
        var parts: [String] = []
        collectTextNodes(into: &parts)
        return parts.joined(separator: "\n")
    }

    var textContent: String {
        var parts: [String] = []
        collectText(into: &parts)
        return parts.joined()
    }

    var innerHTML: String {
        var out = ""
        for item in orderedContents {
            switch item {
            case .text(let s): out += s
            case .element(let el): out += el.outerHTML
            }
        }
        return out
    }

    var outerHTML: String {
        let attrs = attributes.map { "\($0.key)=\"\($0.value)\"" }.joined(separator: " ")
        let open = attrs.isEmpty ? "<\(tag)>" : "<\(tag) \(attrs)>"
        return "\(open)\(innerHTML)</\(tag)>"
    }

    private func collectText(into parts: inout [String]) {
        if tag == "script" || tag == "style" || tag == "noscript" { return }
        for item in orderedContents {
            switch item {
            case .text(let seg):
                parts.append(seg)
            case .element(let child):
                if child.tag == "br" || child.tag == "p" || child.tag == "div" || child.tag == "li" {
                    parts.append("\n")
                }
                child.collectText(into: &parts)
                if child.tag == "p" || child.tag == "div" || child.tag == "li" {
                    parts.append("\n")
                }
            }
        }
    }

    private func collectTextNodes(into parts: inout [String]) {
        if tag == "script" || tag == "style" { return }
        for item in orderedContents {
            switch item {
            case .text(let seg):
                let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { parts.append(t) }
            case .element(let child):
                child.collectTextNodes(into: &parts)
            }
        }
    }

    func findAll(where predicate: (HTMLNode) -> Bool) -> [HTMLNode] {
        var result: [HTMLNode] = []
        for child in children {
            if predicate(child) {
                result.append(child)
            }
            result.append(contentsOf: child.findAll(where: predicate))
        }
        return result
    }

    func querySelectorAll(_ selector: String) -> [HTMLNode] {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let groups = trimmed.components(separatedBy: ",")
        var results: [HTMLNode] = []
        for group in groups {
            let parts = group
                .replacingOccurrences(of: ">", with: " > ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            var current = [self]
            var directOnly = false
            for token in parts {
                if token == ">" {
                    directOnly = true
                    continue
                }
                var next: [HTMLNode] = []
                for node in current {
                    if directOnly {
                        next.append(contentsOf: node.children.filter { Self.matchesSimpleSelector($0, token: token) })
                    } else {
                        next.append(contentsOf: node.findAll { Self.matchesSimpleSelector($0, token: token) })
                    }
                }
                current = next
                directOnly = false
            }
            results.append(contentsOf: current)
        }
        return results
    }

    private static func matchesSimpleSelector(_ node: HTMLNode, token: String) -> Bool {
        var remaining = token
        // Strip CSS pseudo-classes like :first-child / :not(...) so tag/class still matches
        if let colonIdx = remaining.firstIndex(of: ":"), !remaining.contains("[") {
            remaining = String(remaining[..<colonIdx])
        }
        var requiredTag: String?
        var requiredId: String?
        var requiredClasses: [String] = []
        var attrConditions: [(name: String, op: String, value: String)] = []

        // Parse [attr op value] conditions first
        while let open = remaining.firstIndex(of: "["),
              let close = remaining[open...].firstIndex(of: "]"),
              open < close {
            let expr = String(remaining[remaining.index(after: open)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
            remaining.removeSubrange(open...close)
            if let cond = parseAttributeCondition(expr) {
                attrConditions.append(cond)
            }
        }

        // Parse tag, #id, .class
        if !remaining.isEmpty {
            if let hashIdx = remaining.firstIndex(of: "#") {
                let prefix = String(remaining[..<hashIdx])
                if !prefix.isEmpty { requiredTag = prefix.lowercased() }
                let afterHash = String(remaining[remaining.index(after: hashIdx)...])
                let idParts = afterHash.components(separatedBy: ".")
                requiredId = idParts[0]
                requiredClasses.append(contentsOf: idParts.dropFirst())
            } else if remaining.contains(".") {
                let dotParts = remaining.components(separatedBy: ".")
                if !dotParts[0].isEmpty { requiredTag = dotParts[0].lowercased() }
                requiredClasses.append(contentsOf: dotParts.dropFirst())
            } else {
                requiredTag = remaining.lowercased()
            }
        }

        if let t = requiredTag, t != "*", node.tag != t { return false }
        if let id = requiredId, node.attributes["id"] != id { return false }
        for cls in requiredClasses where !cls.isEmpty {
            if !node.classList.contains(cls) { return false }
        }
        for cond in attrConditions {
            guard let actual = node.attributes[cond.name] else { return false }
            switch cond.op {
            case "=":
                if actual != cond.value { return false }
            case "$=":
                if !actual.hasSuffix(cond.value) { return false }
            case "^=":
                if !actual.hasPrefix(cond.value) { return false }
            case "*=":
                if !actual.contains(cond.value) { return false }
            case "~=":
                if (try? NSRegularExpression(pattern: cond.value))?.firstMatch(in: actual, range: NSRange(actual.startIndex..., in: actual)) == nil && !actual.contains(cond.value) {
                    return false
                }
            default:
                break
            }
        }
        return true
    }

    private static func parseAttributeCondition(_ expr: String) -> (name: String, op: String, value: String)? {
        let normalized = expr.replacingOccurrences(of: "～=", with: "~=")
        for op in ["$=", "^=", "*=", "~=", "="] {
            if let range = normalized.range(of: op) {
                let name = String(normalized[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                var val = String(normalized[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                    val = String(val.dropFirst().dropLast())
                }
                return (name, op, val)
            }
        }
        return (normalized.lowercased(), "", "")
    }
}

enum HTMLParser {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr"
    ]

    static func parse(_ html: String) -> HTMLNode {
        let root = HTMLNode(tag: "document")
        var stack: [HTMLNode] = [root]
        var index = html.startIndex

        while index < html.endIndex {
            if html[index] == "<" {
                guard let closeIdx = html[index...].firstIndex(of: ">") else {
                    stack.last?.appendText(String(html[index...]))
                    break
                }
                let rawTag = String(html[html.index(after: index)..<closeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                index = html.index(after: closeIdx)

                if rawTag.hasPrefix("!") || rawTag.hasPrefix("?") {
                    continue
                }
                if rawTag.hasPrefix("/") {
                    let closeName = String(rawTag.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if let matchIdx = stack.lastIndex(where: { $0.tag == closeName }), matchIdx > 0 {
                        stack.removeSubrange(matchIdx..<stack.count)
                    }
                    continue
                }

                let selfClosing = rawTag.hasSuffix("/")
                let tagContent = selfClosing ? String(rawTag.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) : rawTag
                let (tagName, attrs) = parseTagAndAttributes(tagContent)
                guard !tagName.isEmpty else { continue }

                if !selfClosing && (tagName == "script" || tagName == "style") {
                    let closeToken = "</\(tagName)>"
                    if let endRange = html.range(of: closeToken, options: .caseInsensitive, range: index..<html.endIndex) {
                        index = endRange.upperBound
                    }
                    continue
                }

                let node = HTMLNode(tag: tagName, attributes: attrs)
                stack.last?.appendChild(node)

                if !selfClosing && !voidTags.contains(tagName) {
                    stack.append(node)
                }
            } else {
                let nextTag = html[index...].firstIndex(of: "<") ?? html.endIndex
                let text = String(html[index..<nextTag])
                if !text.isEmpty {
                    stack.last?.appendText(text)
                }
                index = nextTag
            }
        }
        return root
    }

    private static let attrRegex = try? NSRegularExpression(pattern: #"([a-zA-Z0-9_:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#)

    private static func parseTagAndAttributes(_ content: String) -> (String, [String: String]) {
        let parts = content.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return ("", [:]) }
        let tagName = String(first).lowercased()
        guard parts.count > 1 else { return (tagName, [:]) }

        let attrString = String(parts[1])
        var attrs: [String: String] = [:]
        if let regex = attrRegex {
            let nsRange = NSRange(attrString.startIndex..., in: attrString)
            for match in regex.matches(in: attrString, range: nsRange) {
                guard let keyRange = Range(match.range(at: 1), in: attrString) else { continue }
                let key = String(attrString[keyRange]).lowercased()
                var val = ""
                for group in 2...4 {
                    if let valRange = Range(match.range(at: group), in: attrString) {
                        val = String(attrString[valRange])
                        break
                    }
                }
                attrs[key] = val
            }
        }
        return (tagName, attrs)
    }
}

@objc protocol LegadoJSExport: JSExport {
    func put(_ key: String, _ value: String)
    func get(_ key: String) -> String
    func ajax(_ urlString: String) -> String
    func base64Encode(_ text: String) -> String
    func base64Decode(_ text: String) -> String
    func hexDecodeToString(_ hex: String) -> String
}

final class LegadoJSBridge: NSObject, LegadoJSExport {
    private let baseUrl: String
    private var storage: [String: String] = [:]

    init(baseUrl: String) {
        self.baseUrl = baseUrl
    }

    func put(_ key: String, _ value: String) {
        storage[key] = value
    }

    func get(_ key: String) -> String {
        storage[key] ?? ""
    }

    func ajax(_ urlString: String) -> String {
        guard let resolved = LegadoSourceEngine.resolveURL(urlString, base: baseUrl),
              let url = URL(string: resolved) else {
            return ""
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let semaphore = DispatchSemaphore(value: 0)
        var output = ""
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data {
                output = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 12)
        return output
    }

    func base64Encode(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
    }

    func base64Decode(_ text: String) -> String {
        guard let data = Data(base64Encoded: text) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func hexDecodeToString(_ hex: String) -> String {
        var bytes: [UInt8] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let byte = UInt8(hex[idx..<next], radix: 16) {
                bytes.append(byte)
            }
            idx = next
        }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }
}
