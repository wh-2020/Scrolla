import Foundation

struct LegadoSearchRule: Codable, Sendable, Hashable {
    var bookList: String?
    var name: String?
    var author: String?
    var bookUrl: String?
    var coverUrl: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var wordCount: String?
    var checkKeyWord: String?
}

struct LegadoBookInfoRule: Codable, Sendable, Hashable {
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var coverUrl: String?
    var tocUrl: String?
    var wordCount: String?
}

struct LegadoTocRule: Codable, Sendable, Hashable {
    var chapterList: String?
    var chapterName: String?
    var chapterUrl: String?
    var nextTocUrl: String?
    var isVolume: String?
}

struct LegadoContentRule: Codable, Sendable, Hashable {
    var content: String?
    var nextContentUrl: String?
    var replaceRegex: String?
    var title: String?
}

struct LegadoBookSourceDTO: Codable, Sendable {
    var bookSourceName: String?
    var bookSourceUrl: String?
    var bookSourceGroup: String?
    var bookSourceType: Int?
    var bookSourceComment: String?
    var enabled: Bool?
    var searchUrl: String?
    var exploreUrl: String?
    var header: String?
    var ruleSearch: LegadoSearchRule?
    var ruleExplore: LegadoSearchRule?
    var ruleBookInfo: LegadoBookInfoRule?
    var ruleToc: LegadoTocRule?
    var ruleContent: LegadoContentRule?

    enum CodingKeys: String, CodingKey {
        case bookSourceName, bookSourceUrl, bookSourceGroup, bookSourceType
        case bookSourceComment, enabled, searchUrl, exploreUrl, header
        case ruleSearch, ruleExplore, ruleBookInfo, ruleToc, ruleContent
    }

    init(
        bookSourceName: String? = nil,
        bookSourceUrl: String? = nil,
        bookSourceGroup: String? = nil,
        bookSourceType: Int? = nil,
        bookSourceComment: String? = nil,
        enabled: Bool? = nil,
        searchUrl: String? = nil,
        exploreUrl: String? = nil,
        header: String? = nil,
        ruleSearch: LegadoSearchRule? = nil,
        ruleExplore: LegadoSearchRule? = nil,
        ruleBookInfo: LegadoBookInfoRule? = nil,
        ruleToc: LegadoTocRule? = nil,
        ruleContent: LegadoContentRule? = nil
    ) {
        self.bookSourceName = bookSourceName
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceType = bookSourceType
        self.bookSourceComment = bookSourceComment
        self.enabled = enabled
        self.searchUrl = searchUrl
        self.exploreUrl = exploreUrl
        self.header = header
        self.ruleSearch = ruleSearch
        self.ruleExplore = ruleExplore
        self.ruleBookInfo = ruleBookInfo
        self.ruleToc = ruleToc
        self.ruleContent = ruleContent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookSourceName = try? c.decodeIfPresent(String.self, forKey: .bookSourceName)
        bookSourceUrl = try? c.decodeIfPresent(String.self, forKey: .bookSourceUrl)
        bookSourceGroup = try? c.decodeIfPresent(String.self, forKey: .bookSourceGroup)
        bookSourceComment = try? c.decodeIfPresent(String.self, forKey: .bookSourceComment)
        searchUrl = try? c.decodeIfPresent(String.self, forKey: .searchUrl)
        exploreUrl = try? c.decodeIfPresent(String.self, forKey: .exploreUrl)
        header = try? c.decodeIfPresent(String.self, forKey: .header)

        if let intType = try? c.decodeIfPresent(Int.self, forKey: .bookSourceType) {
            bookSourceType = intType
        } else if let strType = try? c.decodeIfPresent(String.self, forKey: .bookSourceType) {
            bookSourceType = Int(strType)
        }

        if let boolEnabled = try? c.decodeIfPresent(Bool.self, forKey: .enabled) {
            enabled = boolEnabled
        } else if let intEnabled = try? c.decodeIfPresent(Int.self, forKey: .enabled) {
            enabled = intEnabled != 0
        }

        ruleSearch = try? c.decodeIfPresent(LegadoSearchRule.self, forKey: .ruleSearch)
        ruleExplore = try? c.decodeIfPresent(LegadoSearchRule.self, forKey: .ruleExplore)
        ruleBookInfo = try? c.decodeIfPresent(LegadoBookInfoRule.self, forKey: .ruleBookInfo)
        ruleToc = try? c.decodeIfPresent(LegadoTocRule.self, forKey: .ruleToc)
        ruleContent = try? c.decodeIfPresent(LegadoContentRule.self, forKey: .ruleContent)
    }
}

struct LegadoSearchResult: Identifiable, Hashable, Sendable {
    let id: String
    let sourceId: UUID
    let sourceName: String
    let title: String
    let author: String
    let intro: String
    let kind: String
    let lastChapter: String
    let bookUrl: String
    let coverUrl: String?
}

struct LegadoBookInfo: Sendable {
    var title: String
    var author: String
    var intro: String
    var kind: String
    var lastChapter: String
    var coverUrl: String?
    var tocUrl: String
}

struct LegadoChapterItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let index: Int
    let title: String
    let url: String
}

struct LegadoExploreCategory: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: String
}

struct BookSourceSnapshot: Sendable {
    let id: UUID
    let name: String
    let url: String
    let searchPath: String
    let headerJSON: String
    let searchRule: LegadoSearchRule?
    let exploreRule: LegadoSearchRule?
    let bookInfoRule: LegadoBookInfoRule?
    let tocRule: LegadoTocRule?
    let contentRule: LegadoContentRule?
}

extension BookSource {
    var snapshot: BookSourceSnapshot {
        BookSourceSnapshot(
            id: id,
            name: name,
            url: url,
            searchPath: searchPath,
            headerJSON: headerJSON,
            searchRule: decodedSearchRule,
            exploreRule: decodedExploreRule,
            bookInfoRule: decodedBookInfoRule,
            tocRule: decodedTocRule,
            contentRule: decodedContentRule
        )
    }
    var decodedSearchRule: LegadoSearchRule? {
        guard !ruleSearchJSON.isEmpty, let data = ruleSearchJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LegadoSearchRule.self, from: data)
    }

    var decodedExploreRule: LegadoSearchRule? {
        guard !ruleExploreJSON.isEmpty, let data = ruleExploreJSON.data(using: .utf8) else { return decodedSearchRule }
        return (try? JSONDecoder().decode(LegadoSearchRule.self, from: data)) ?? decodedSearchRule
    }

    var decodedBookInfoRule: LegadoBookInfoRule? {
        guard !ruleBookInfoJSON.isEmpty, let data = ruleBookInfoJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LegadoBookInfoRule.self, from: data)
    }

    var decodedTocRule: LegadoTocRule? {
        guard !ruleTocJSON.isEmpty, let data = ruleTocJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LegadoTocRule.self, from: data)
    }

    var decodedContentRule: LegadoContentRule? {
        guard !ruleContentJSON.isEmpty, let data = ruleContentJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LegadoContentRule.self, from: data)
    }

    var exploreCategories: [LegadoExploreCategory] {
        guard !exploreUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        // Legado exploreUrl can be JSON array [{"title":"玄幻","url":"..."}] or "玄幻::url\n都市::url"
        let trimmed = exploreUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), let data = trimmed.data(using: .utf8) {
            struct RawCat: Decodable { let title: String?; let url: String? }
            if let cats = try? JSONDecoder().decode([RawCat].self, from: data) {
                return cats.compactMap { c in
                    guard let t = c.title, !t.isEmpty, let u = c.url, !u.isEmpty else { return nil }
                    return LegadoExploreCategory(id: "\(t)-\(u)", title: t, url: u)
                }
            }
        }
        return trimmed
            .components(separatedBy: CharacterSet(charactersIn: "\n&"))
            .compactMap { line in
                let parts = line.components(separatedBy: "::")
                guard parts.count >= 2 else { return nil }
                let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let url = parts[1...].joined(separator: "::").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty, !url.isEmpty else { return nil }
                return LegadoExploreCategory(id: "\(title)-\(url)", title: title, url: url)
            }
    }

    func applyDTO(_ dto: LegadoBookSourceDTO) {
        let encoder = JSONEncoder()
        if let name = dto.bookSourceName, !name.isEmpty { self.name = name }
        if let url = dto.bookSourceUrl, !url.isEmpty { self.url = url }
        if let group = dto.bookSourceGroup, !group.isEmpty { self.group = group }
        if let enabled = dto.enabled { self.isEnabled = enabled }
        if let searchUrl = dto.searchUrl, !searchUrl.isEmpty { self.searchPath = searchUrl }
        if let type = dto.bookSourceType { self.bookSourceType = type }
        if let comment = dto.bookSourceComment { self.bookSourceComment = comment }
        if let header = dto.header { self.headerJSON = header }
        if let explore = dto.exploreUrl { self.exploreUrl = explore }
        if let rs = dto.ruleSearch, let d = try? encoder.encode(rs) { self.ruleSearchJSON = String(data: d, encoding: .utf8) ?? "" }
        if let re = dto.ruleExplore, let d = try? encoder.encode(re) { self.ruleExploreJSON = String(data: d, encoding: .utf8) ?? "" }
        if let rbi = dto.ruleBookInfo, let d = try? encoder.encode(rbi) { self.ruleBookInfoJSON = String(data: d, encoding: .utf8) ?? "" }
        if let rt = dto.ruleToc, let d = try? encoder.encode(rt) { self.ruleTocJSON = String(data: d, encoding: .utf8) ?? "" }
        if let rc = dto.ruleContent, let d = try? encoder.encode(rc) { self.ruleContentJSON = String(data: d, encoding: .utf8) ?? "" }
    }

    func toDTO() -> LegadoBookSourceDTO {
        LegadoBookSourceDTO(
            bookSourceName: name,
            bookSourceUrl: url,
            bookSourceGroup: group,
            bookSourceType: bookSourceType,
            bookSourceComment: bookSourceComment.isEmpty ? nil : bookSourceComment,
            enabled: isEnabled,
            searchUrl: searchPath,
            exploreUrl: exploreUrl.isEmpty ? nil : exploreUrl,
            header: headerJSON.isEmpty ? nil : headerJSON,
            ruleSearch: decodedSearchRule,
            ruleExplore: decodedExploreRule,
            ruleBookInfo: decodedBookInfoRule,
            ruleToc: decodedTocRule,
            ruleContent: decodedContentRule
        )
    }
}
