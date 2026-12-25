import CryptoKit
import Foundation

enum AIFilterError: LocalizedError {
    case missingAPIKey
    case invalidEndpoint
    case httpError(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: "未配置 AI 过滤 API Key"
        case .invalidEndpoint: "无效的 AI 接口地址"
        case .httpError(let code): "AI 请求失败 (HTTP \(code))"
        case .invalidResponse: "无法解析 AI 返回的过滤结果"
        }
    }
}

enum ContentFilterService {
    nonisolated(unsafe) private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let c = NSCache<NSString, NSRegularExpression>()
        c.countLimit = 100
        return c
    }()

    private static func compiledRegex(for pattern: String) -> NSRegularExpression? {
        let key = pattern as NSString
        if let cached = regexCache.object(forKey: key) {
            return cached
        }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        regexCache.setObject(regex, forKey: key)
        return regex
    }

    static let builtInRuleTemplates: [(name: String, pattern: String, replacement: String, isRegex: Bool)] = [
        ("首发域名提示", #"(请记住)?本书首发域名[^\n]*"#, "", true),
        ("一秒记住广告", #"天才一秒记住[^\n]*"#, "", true),
        ("未完翻页提示", #"本章未完[，,]点击下一页继续阅读[^\n]*"#, "", true),
        ("手机阅读水印", #"手机阅读[^\n]*|WAP\.[^\s]+"#, "", true),
        ("网页链接水印", #"(https?://|www\.)[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(/\S*)?"#, "", true),
        ("求票求收藏", #"^\s*(PS|ps|ＰＳ|求月票|求推荐票|求收藏|求订阅|感谢.*打赏).*$"#, "", true)
    ]

    struct ReplaceRuleSnapshot: Sendable {
        let pattern: String
        let replacement: String
        let isRegex: Bool
        let scope: String
        let isEnabled: Bool
    }

    static func applyRules(
        _ rules: [ReplaceRule],
        bookTitle: String,
        to paragraphs: [String]
    ) -> [String] {
        let snapshots = rules.map {
            ReplaceRuleSnapshot(pattern: $0.pattern, replacement: $0.replacement, isRegex: $0.isRegex, scope: $0.scope, isEnabled: $0.isEnabled)
        }
        return applyRuleSnapshots(snapshots, bookTitle: bookTitle, to: paragraphs)
    }

    static func applyRuleSnapshots(
        _ rules: [ReplaceRuleSnapshot],
        bookTitle: String,
        to paragraphs: [String]
    ) -> [String] {
        let activeRules = rules.filter { rule in
            guard rule.isEnabled, !rule.pattern.isEmpty else { return false }
            return rule.scope.isEmpty || rule.scope == bookTitle
        }
        guard !activeRules.isEmpty else { return paragraphs }

        return paragraphs.compactMap { para in
            var current = para
            for rule in activeRules {
                if rule.isRegex {
                    if let regex = compiledRegex(for: rule.pattern) {
                        let range = NSRange(current.startIndex..., in: current)
                        current = regex.stringByReplacingMatches(in: current, range: range, withTemplate: rule.replacement)
                    }
                } else {
                    current = current.replacingOccurrences(of: rule.pattern, with: rule.replacement)
                }
            }
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    static func heuristicStripAds(from paragraphs: [String]) -> (cleaned: [String], removedCount: Int) {
        let adKeywords = [
            "请记住本书首发域名", "天才一秒记住", "本章未完", "点击下一页继续阅读",
            "笔趣阁", "顶点小说", "最新章节", "无弹窗", "手机阅读", "加入书签",
            "投推荐票", "上一章", "章节目录", "下一章"
        ]
        var kept: [String] = []
        var removed = 0
        for p in paragraphs {
            let isShortAd = p.count < 80 && adKeywords.contains(where: { p.contains($0) })
            if isShortAd {
                removed += 1
            } else {
                kept.append(p)
            }
        }
        return (kept, removed)
    }

    static func aiFilterChapter(
        paragraphs: [String],
        apiKey: String,
        baseURL: String,
        model: String
    ) async throws -> (cleaned: [String], removedCount: Int) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIFilterError.missingAPIKey }

        guard let url = resolveChatCompletionsURL(from: baseURL) else {
            throw AIFilterError.invalidEndpoint
        }

        let numberedText = paragraphs.enumerated()
            .map { "[\($0.offset)] \($0.element)" }
            .joined(separator: "\n")

        let systemPrompt = """
        你是一个小说正文净化助手。给定带编号的小说章节段落，请识别其中属于「网站广告、域名水印、防盗提示、求月票/求推荐票/作者PS无关碎碎念、上下章导航」的段落编号。
        注意：绝对不要误删任何小说正文剧情、对话或章节标题。
        请仅返回一个 JSON 数组，包含需要删除的段落编号（整数），例如 [0, 12]。如果没有广告则返回 []。
        """

        let payload: [String: Any] = [
            "model": model.isEmpty ? "gpt-4o-mini" : model,
            "temperature": 0,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": numberedText]
            ]
        ]

        let data = try await postAIChatCompletion(url: url, apiKey: trimmedKey, payload: payload)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIFilterError.invalidResponse
        }

        let indices = parseIndexArray(from: content)
        let indexSet = Set(indices)
        let cleaned = paragraphs.enumerated()
            .filter { !indexSet.contains($0.offset) }
            .map(\.element)
        return (cleaned, paragraphs.count - cleaned.count)
    }

    private static let aiSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 35
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }()

    static func resolveChatCompletionsURL(from rawBaseURL: String) -> URL? {
        var str = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !str.isEmpty else { return nil }
        if !str.lowercased().hasPrefix("http://") && !str.lowercased().hasPrefix("https://") {
            str = "https://\(str)"
        }
        str = str.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if str.hasSuffix("/chat/completions") {
            return URL(string: str)
        }
        guard let parsed = URL(string: str) else { return nil }
        if parsed.path.isEmpty || parsed.path == "/" {
            return URL(string: "\(str)/v1/chat/completions")
        }
        return URL(string: "\(str)/chat/completions")
    }

    static func postAIChatCompletion(url: URL, apiKey: String, payload: [String: Any], timeout: TimeInterval = 25) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("close", forHTTPHeaderField: "Connection")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        var lastError: Error?
        for attempt in 0..<2 {
            do {
                let (data, response) = try await aiSession.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw AIFilterError.httpError(http.statusCode)
                }
                return data
            } catch let urlErr as URLError where attempt == 0 && (urlErr.code == .networkConnectionLost || urlErr.code == .timedOut) {
                lastError = urlErr
                try? await Task.sleep(for: .milliseconds(350))
                continue
            } catch {
                throw error
            }
        }
        throw lastError ?? AIFilterError.invalidResponse
    }

    static func testAIConnection(apiKey: String, baseURL: String, model: String) async throws -> Int {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIFilterError.missingAPIKey }

        guard let url = resolveChatCompletionsURL(from: baseURL) else {
            throw AIFilterError.invalidEndpoint
        }

        let payload: [String: Any] = [
            "model": model.isEmpty ? "deepseek-chat" : model,
            "max_tokens": 5,
            "messages": [
                ["role": "user", "content": "hi"]
            ]
        ]
        let start = CFAbsoluteTimeGetCurrent()
        _ = try await postAIChatCompletion(url: url, apiKey: trimmedKey, payload: payload)
        return Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
    }

    static func parseIndexArray(from content: String) -> [Int] {
        guard let start = content.firstIndex(of: "["),
              let end = content[start...].firstIndex(of: "]") else {
            return []
        }
        let slice = String(content[start...end])
        guard let data = slice.data(using: .utf8),
              let arr = try? JSONDecoder().decode([Int].self, from: data) else {
            return []
        }
        return arr
    }
}

// MARK: - Multi-Role Dialogue Script Engine (Local Heuristic + AI Enhancement)

enum DialogueRole: String, Codable, Sendable {
    case narration = "n"
    case male = "m"
    case female = "f"
    case other = "o"

    var displayName: String {
        switch self {
        case .narration: "旁白"
        case .male: "男声"
        case .female: "女声"
        case .other: "其他角色"
        }
    }
}

struct DialogueSegment: Codable, Hashable, Sendable {
    let role: DialogueRole
    let text: String
}

enum DialogueScriptService {
    private static let maleHints = [
        "他", "男人", "男子", "少年", "青年", "大汉", "师兄", "师弟",
        "公子", "少爷", "先生", "父亲", "爸爸", "哥哥", "大哥", "兄弟", "大叔", "小子", "汉子",
        "叔", "伯", "爷", "舅", "道长", "大师", "和尚", "皇帝", "皇上", "太子", "王爷", "掌门"
    ]

    private static let femaleHints = [
        "她", "女人", "女子", "少女", "姑娘", "小姐", "师姐", "师妹", "女孩", "女生",
        "母亲", "妈妈", "姐姐", "妹妹", "仙子", "夫人", "阿姨", "小妹",
        "姑姐", "姑姑", "姑妈", "姑母", "姑", "姨", "婶", "嫂", "媳", "婆", "娘",
        "公主", "郡主", "圣女", "魔女", "妃", "皇后", "太后"
    ]

    private static let otherHints = [
        "老者", "老夫", "老头", "长老", "师父", "前辈", "老妇", "老太太",
        "孩童", "小童", "小孩", "稚童", "童子", "丫鬟", "系统", "机械音", "声音响起"
    ]

    private static let quotePairs: [(open: Character, close: Character)] = [
        ("“", "”"),
        ("「", "」"),
        ("『", "』"),
        ("\"", "\"")
    ]

    private static let protagonistKeyPrefix = "tts.protagonistRole."

    static func protagonistRole(for bookId: UUID) -> DialogueRole? {
        guard let raw = UserDefaults.standard.string(forKey: "\(protagonistKeyPrefix)\(bookId.uuidString)") else {
            return nil
        }
        switch raw {
        case "m": return .male
        case "f": return .female
        case "o": return .other
        default: return nil
        }
    }

    static func saveProtagonistRole(_ role: DialogueRole, for bookId: UUID) {
        guard role == .male || role == .female || role == .other else { return }
        UserDefaults.standard.set(role.rawValue, forKey: "\(protagonistKeyPrefix)\(bookId.uuidString)")
    }

    /// Infers likely protagonist gender from dominant third-person pronouns and role nouns in a chapter.
    static func inferProtagonistRole(from paragraphs: [String]) -> DialogueRole? {
        var maleScore = 0
        var femaleScore = 0
        for para in paragraphs.prefix(80) {
            for ch in para {
                if ch == "他" { maleScore += 1 }
                else if ch == "她" { femaleScore += 1 }
            }
            if para.contains("男主") || para.contains("少爷") || para.contains("公子") || para.contains("少年") { maleScore += 2 }
            if para.contains("女主") || para.contains("小姐") || para.contains("仙子") || para.contains("姑娘") || para.contains("少女") { femaleScore += 2 }
        }
        if maleScore >= 2 && maleScore >= femaleScore * 2 { return .male }
        if femaleScore >= 2 && femaleScore >= maleScore * 2 { return .female }
        return nil
    }

    private static func tokenizeParts(from trimmed: String) -> [(isQuote: Bool, text: String)] {
        var rawParts: [(isQuote: Bool, text: String)] = []
        let chars = Array(trimmed)
        var i = 0
        var narrationStart = 0

        while i < chars.count {
            if let pair = quotePairs.first(where: { $0.open == chars[i] }) {
                if i > narrationStart {
                    rawParts.append((false, String(chars[narrationStart..<i])))
                }
                var j = i + 1
                while j < chars.count && chars[j] != pair.close {
                    j += 1
                }
                if j < chars.count {
                    rawParts.append((true, String(chars[(i + 1)..<j])))
                    i = j + 1
                    narrationStart = i
                } else {
                    rawParts.append((true, String(chars[(i + 1)..<chars.count])))
                    i = chars.count
                    narrationStart = i
                }
            } else {
                i += 1
            }
        }
        if narrationStart < chars.count {
            rawParts.append((false, String(chars[narrationStart..<chars.count])))
        }
        return rawParts
    }

    /// Splits a paragraph into narration & dialogue segments with heuristic gender inference.
    static func parseLocally(
        paragraph: String,
        previousDialogueRole: DialogueRole? = nil,
        protagonistRole: DialogueRole? = nil
    ) -> [DialogueSegment] {
        let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Fast check: no quotes -> pure narration
        let hasQuotes = quotePairs.contains { pair in
            trimmed.contains(pair.open)
        }
        guard hasQuotes else {
            return hasSpeakableCharacters(trimmed) ? [DialogueSegment(role: .narration, text: trimmed)] : []
        }

        let rawParts = tokenizeParts(from: trimmed)

        var result: [DialogueSegment] = []
        var lastDialogueRole: DialogueRole? = previousDialogueRole

        for (idx, part) in rawParts.enumerated() {
            let clean = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard hasSpeakableCharacters(clean) else { continue }

            if !part.isQuote {
                result.append(DialogueSegment(role: .narration, text: clean))
                continue
            }

            // Inspect nearby narration context: prefer preceding attribution ("她笑道："), then trailing ("……她说道")
            let prevContext = (idx > 0 && !rawParts[idx - 1].isQuote) ? String(rawParts[idx - 1].text.suffix(28)) : ""
            let nextContext = (idx + 1 < rawParts.count && !rawParts[idx + 1].isQuote) ? String(rawParts[idx + 1].text.prefix(28)) : ""

            // Keep quoted nouns, terms, titles, and sound effects inside narration as .narration
            if isLikelyNarrationQuote(
                inner: clean,
                prevContext: prevContext,
                nextContext: nextContext,
                isStandalone: rawParts.count == 1
            ) {
                result.append(DialogueSegment(role: .narration, text: clean))
                continue
            }

            var role = inferGender(from: prevContext)
            if role == .narration {
                role = inferGender(from: nextContext)
            }
            if role == .narration {
                // Quote-leading unattributed dialogue is typically spoken by the protagonist when known
                let startsWithQuote = (idx == 0 && part.isQuote)
                if startsWithQuote, let protagonistRole, protagonistRole != .narration {
                    role = protagonistRole
                } else if let prevRole = lastDialogueRole {
                    role = (prevRole == .male) ? .female : .male
                } else if let protagonistRole, protagonistRole != .narration {
                    role = protagonistRole
                } else {
                    role = .male
                }
            }
            lastDialogueRole = role
            result.append(DialogueSegment(role: role, text: clean))
        }

        if result.isEmpty, hasSpeakableCharacters(trimmed) {
            return [DialogueSegment(role: .narration, text: trimmed)]
        }
        return mergeAdjacentSameRole(result)
    }

    private static let speechTriggerMarkers = [
        "：", ":", "说", "道", "问", "喊", "叫", "骂", "笑", "叹", "喝",
        "喃", "语", "答", "回", "劝", "嘱", "吩咐", "开口", "冷哼", "传音", "低声", "大喝"
    ]

    private static let narrationQuotePrefixMarkers = [
        "所谓", "称为", "叫做", "名为", "名叫", "号称", "只听", "发出",
        "写着", "刻着", "印着", "挂着", "贴着", "的", "这", "那", "一种"
    ]

    private static let narrationQuoteSuffixMarkers = [
        "一声", "二字", "两字", "三字", "四字", "两个字", "三个字", "四个字",
        "之称", "之名", "字样", "牌匾", "称号", "境界", "功法", "秘籍", "的意思"
    ]

    private static func isLikelyNarrationQuote(
        inner: String,
        prevContext: String,
        nextContext: String,
        isStandalone: Bool
    ) -> Bool {
        guard !isStandalone else { return false }

        let prevTrimmed = prevContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextTrimmed = nextContext.trimmingCharacters(in: .whitespacesAndNewlines)

        // If preceded by a speech verb or colon, treat as real dialogue
        let prevTail = String(prevTrimmed.suffix(8))
        if prevTrimmed.hasSuffix("：") || prevTrimmed.hasSuffix(":") ||
            speechTriggerMarkers.contains(where: { prevTail.contains($0) }) {
            return false
        }

        // Explicit non-dialogue prefix or suffix markers (e.g. 被称为“剑圣”, 只听“咔嚓”一声)
        if narrationQuotePrefixMarkers.contains(where: { prevTrimmed.hasSuffix($0) }) ||
            narrationQuoteSuffixMarkers.contains(where: { nextTrimmed.hasPrefix($0) }) {
            return true
        }

        // Short embedded quote without sentence-ending or clause punctuation is typically a noun/term/emphasis
        let sentenceEnders: Set<Character> = ["。", "！", "？", "…", "~", "!", "?"]
        let clausePuncts: Set<Character> = ["，", ",", "；", ";", "。", "！", "？", "!", "?"]
        let endsWithSentencePunct = inner.last.map { sentenceEnders.contains($0) } ?? false
        let hasClausePunct = inner.contains { clausePuncts.contains($0) }

        if !endsWithSentencePunct && !hasClausePunct && inner.count <= 14 {
            return true
        }

        return false
    }

    private static func mergeAdjacentSameRole(_ segments: [DialogueSegment]) -> [DialogueSegment] {
        var merged: [DialogueSegment] = []
        for seg in segments {
            if let last = merged.last, last.role == seg.role {
                merged[merged.count - 1] = DialogueSegment(role: seg.role, text: "\(last.text) \(seg.text)")
            } else {
                merged.append(seg)
            }
        }
        return merged
    }

    private static func inferGender(from context: String) -> DialogueRole {
        var otherScore = 0
        for hint in otherHints where context.contains(hint) {
            otherScore += 2
        }
        var maleScore = 0
        var femaleScore = 0
        for hint in maleHints where context.contains(hint) {
            maleScore += (hint == "他" ? 2 : 1)
        }
        for hint in femaleHints where context.contains(hint) {
            femaleScore += (hint == "她" ? 2 : 1)
        }
        if otherScore >= 2 && otherScore >= maleScore && otherScore >= femaleScore {
            return .other
        }
        if maleScore > femaleScore { return .male }
        if femaleScore > maleScore { return .female }
        return .narration
    }

    private static func hasSpeakableCharacters(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }

    // MARK: - AI Script Analysis & Disk Cache

    private static var scriptCacheDir: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("TTSDialogueScripts", isDirectory: true)
    }

    static func cacheKey(bookId: UUID, chapterIndex: Int, paragraphs: [String]) -> String {
        let head = paragraphs.prefix(3).joined(separator: "|")
        let raw = "v2|\(bookId.uuidString)|\(chapterIndex)|\(paragraphs.count)|\(head.hashValue)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func loadCachedChapterScript(bookId: UUID, chapterIndex: Int, paragraphs: [String]) -> [[DialogueSegment]]? {
        let key = cacheKey(bookId: bookId, chapterIndex: chapterIndex, paragraphs: paragraphs)
        let url = scriptCacheDir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([[DialogueSegment]].self, from: data),
              decoded.count == paragraphs.count else {
            return nil
        }
        return decoded
    }

    private static func saveCachedChapterScript(_ script: [[DialogueSegment]], bookId: UUID, chapterIndex: Int, paragraphs: [String]) {
        let key = cacheKey(bookId: bookId, chapterIndex: chapterIndex, paragraphs: paragraphs)
        try? FileManager.default.createDirectory(at: scriptCacheDir, withIntermediateDirectories: true)
        let url = scriptCacheDir.appendingPathComponent("\(key).json")
        if let data = try? JSONEncoder().encode(script) {
            try? data.write(to: url, options: .atomic)
        }
    }

    struct AIParagraphScript: Decodable, Sendable {
        let i: Int
        let s: [AISegment]
    }

    struct AISegment: Decodable, Sendable {
        let r: String
        let t: String
    }

    /// Analyzes a chapter with an OpenAI-compatible LLM (e.g. DeepSeek) to assign narration / male / female roles.
    /// Falls back to `parseLocally` for any paragraph not returned or on failure.
    static func resolveChapterScriptWithAI(
        bookId: UUID,
        chapterIndex: Int,
        paragraphs: [String],
        apiKey: String,
        baseURL: String,
        model: String
    ) async throws -> [[DialogueSegment]] {
        if let cached = loadCachedChapterScript(bookId: bookId, chapterIndex: chapterIndex, paragraphs: paragraphs) {
            return cached
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIFilterError.missingAPIKey }

        guard let url = ContentFilterService.resolveChatCompletionsURL(from: baseURL) else {
            throw AIFilterError.invalidEndpoint
        }

        var effectiveProtagonist = protagonistRole(for: bookId) ?? inferProtagonistRole(from: paragraphs)
        if let effectiveProtagonist {
            saveProtagonistRole(effectiveProtagonist, for: bookId)
        }

        // Start with local heuristic baseline for every paragraph (propagating lastDialogueRole across paragraphs)
        var finalScript: [[DialogueSegment]] = []
        var rollingDialogueRole: DialogueRole?
        for para in paragraphs {
            let segs = parseLocally(paragraph: para, previousDialogueRole: rollingDialogueRole, protagonistRole: effectiveProtagonist)
            if let lastRole = segs.last(where: { $0.role != .narration })?.role {
                rollingDialogueRole = lastRole
            }
            finalScript.append(segs)
        }

        // Tokenize all paragraphs once so AI quote counts match rawParts 1-to-1
        let tokenizedParagraphs = paragraphs.map { para -> [(isQuote: Bool, text: String)] in
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard quotePairs.contains(where: { trimmed.contains($0.open) }) else {
                return hasSpeakableCharacters(trimmed) ? [(false, trimmed)] : []
            }
            return tokenizeParts(from: trimmed)
        }

        let hasAnyDialogue = paragraphs.indices.contains { idx in
            finalScript[idx].contains(where: { $0.role != .narration })
        }
        guard hasAnyDialogue else {
            saveCachedChapterScript(finalScript, bookId: bookId, chapterIndex: chapterIndex, paragraphs: paragraphs)
            return finalScript
        }

        // Send contiguous scene windows (40 paragraphs + 4 overlap) so AI sees full character & scene context
        let batchSize = 40
        let overlap = 4
        for batchStart in stride(from: 0, to: paragraphs.count, by: batchSize) {
            try Task.checkCancellation()
            let batchEnd = min(batchStart + batchSize, paragraphs.count)
            let batchHasDialogue = (batchStart..<batchEnd).contains { idx in
                finalScript[idx].contains(where: { $0.role != .narration })
            }
            guard batchHasDialogue else { continue }

            let contextStart = max(0, batchStart - overlap)
            var quoteCountsByPara: [Int: Int] = [:]
            let lines = (contextStart..<batchEnd).map { idx -> String in
                let rawParts = tokenizedParagraphs[idx]
                let qCount = rawParts.filter { $0.isQuote && hasSpeakableCharacters($0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }.count
                if idx >= batchStart, qCount > 0 {
                    quoteCountsByPara[idx] = qCount
                    return "[\(idx)|\(qCount)引] \(paragraphs[idx])"
                } else {
                    let snippet = String(paragraphs[idx].trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                    return "[\(idx)] \(snippet)"
                }
            }.joined(separator: "\n")

            let protagonistLine = effectiveProtagonist.map { "已知本书主角性别为 \($0.rawValue)。" } ?? "请根据剧情推断主角性别并写入\"_p\"字段(m/f)。"
            let systemPrompt = """
            你是专业中文小说有声剧剧本导演。输入是连贯的小说段落：
            - `[号]` 为纯叙述场景上下文（无需输出）
            - `[号|N引]` 表示该段含 N 处引号内容（按出现顺序编号 1..N）

            请结合完整上下文与出场人物，判断每处引号的说话人声音类型：
            - m：男声角色
            - f：女声角色
            - o：其他角色（老人/孩童/系统提示音等）
            - n：旁白（专有名词、功法称号、拟声词、强调词，非人物开口说话）

            \(protagonistLine)
            【关键规则】
            1. 多轮无主语连续对话时，结合上下文出场人物轮流交替判断，切勿全部标成同一角色。
            2. 段落直接以引号开头且无明确说话人时，结合上文动作与主角性别判断。
            3. 注意称谓性别：姑姐/姑姑/姨/婶/师姐/师妹/小姐/夫人=f，师兄/师弟/大伯/叔/道长=m。
            4. 仅输出 `[号|N引]` 段落的紧凑 JSON，值长度必须严格等于 N。

            【示例】
            输入：
            [10] 林动推门走进大厅，姑姑林婉正坐在桌旁喝茶。
            [11|2引] 他收起“破军刀”，问道：“这么晚还没睡？”
            [12|1引] “等你回来。”
            输出：
            {"_p":"m","11":"nm","12":"f"}

            只输出 JSON 对象，禁止输出任何解释或原文。
            """

            let payload: [String: Any] = [
                "model": model.isEmpty ? "deepseek-chat" : model,
                "temperature": 0.1,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": lines]
                ]
            ]

            let data = try await ContentFilterService.postAIChatCompletion(url: url, apiKey: trimmedKey, payload: payload, timeout: 45)

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                throw AIFilterError.invalidResponse
            }

            let parsed = parseCompactRoleResponse(from: content)
            if let detectedProtagonist = parsed.protagonist, detectedProtagonist != .narration {
                effectiveProtagonist = detectedProtagonist
                saveProtagonistRole(detectedProtagonist, for: bookId)
            }

            for (paraIdx, roles) in parsed.roles {
                guard tokenizedParagraphs.indices.contains(paraIdx),
                      quoteCountsByPara[paraIdx] != nil,
                      !roles.isEmpty else { continue }

                let rawParts = tokenizedParagraphs[paraIdx]
                var rebuilt: [DialogueSegment] = []
                var roleCursor = 0
                for part in rawParts {
                    let clean = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard hasSpeakableCharacters(clean) else { continue }
                    if !part.isQuote {
                        rebuilt.append(DialogueSegment(role: .narration, text: clean))
                    } else if roleCursor < roles.count {
                        rebuilt.append(DialogueSegment(role: roles[roleCursor], text: clean))
                        roleCursor += 1
                    } else {
                        let fallbackRole = finalScript[paraIdx].first(where: { $0.text == clean })?.role ?? .narration
                        rebuilt.append(DialogueSegment(role: fallbackRole, text: clean))
                    }
                }
                if !rebuilt.isEmpty {
                    finalScript[paraIdx] = mergeAdjacentSameRole(rebuilt)
                }
            }
        }

        saveCachedChapterScript(finalScript, bookId: bookId, chapterIndex: chapterIndex, paragraphs: paragraphs)
        return finalScript
    }

    static func parseCompactRoleMap(from content: String) -> [Int: [DialogueRole]] {
        parseCompactRoleResponse(from: content).roles
    }

    static func parseCompactRoleResponse(from content: String) -> (protagonist: DialogueRole?, roles: [Int: [DialogueRole]]) {
        guard let start = content.firstIndex(of: "{"),
              let end = content.lastIndex(of: "}"),
              start <= end else {
            return (nil, [:])
        }
        let slice = String(content[start...end])
        guard let data = slice.data(using: .utf8),
              let rawDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, [:])
        }
        var protagonist: DialogueRole?
        if let pRaw = rawDict["_p"] as? String {
            switch pRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "m": protagonist = .male
            case "f": protagonist = .female
            case "o": protagonist = .other
            default: break
            }
        }
        var result: [Int: [DialogueRole]] = [:]
        for (k, v) in rawDict {
            guard let paraIdx = Int(k.trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            if let str = v as? String {
                let roles: [DialogueRole] = str.lowercased().compactMap { ch in
                    switch ch {
                    case "m": return .male
                    case "f": return .female
                    case "o": return .other
                    case "n": return .narration
                    default: return nil
                    }
                }
                if !roles.isEmpty { result[paraIdx] = roles }
            } else if let arr = v as? [String] {
                let roles: [DialogueRole] = arr.compactMap { s in
                    switch s.lowercased() {
                    case "m": return .male
                    case "f": return .female
                    case "o": return .other
                    case "n": return .narration
                    default: return nil
                    }
                }
                if !roles.isEmpty { result[paraIdx] = roles }
            }
        }
        return (protagonist, result)
    }

    static func parseAIScriptArray(from content: String) -> [AIParagraphScript] {
        guard let start = content.firstIndex(of: "["),
              let end = content.lastIndex(of: "]"),
              start <= end else {
            return []
        }
        let slice = String(content[start...end])
        guard let data = slice.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([AIParagraphScript].self, from: data) else {
            return []
        }
        return decoded
    }
}
