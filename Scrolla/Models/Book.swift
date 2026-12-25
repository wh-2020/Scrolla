import Foundation
import SwiftData

@Model
final class Book {
    @Attribute(.unique) var id: UUID
    var title: String
    var author: String
    var bookDescription: String
    /// Relative path inside Documents/ (e.g. "Books/<uuid>")
    var folderRelativePath: String
    /// Relative path inside book folder (e.g. "OEBPS/images/cover.jpg")
    var coverRelativePath: String?
    /// "epub", "txt", or "online"
    var fileFormat: String
    var fileSize: Int64
    var addedAt: Date
    var lastReadAt: Date?
    var readingProgress: Double
    var currentChapterIndex: Int
    var currentParagraphIndex: Int
    var totalChapters: Int
    var isPinned: Bool
    var groupName: String
    var readingModeRaw: String
    /// JSON-encoded Set<String> of collapsed TOC item IDs
    var collapsedTOCIdsData: Data?
    /// Online book source fields
    var sourceId: UUID?
    var bookUrl: String?
    var tocUrl: String?
    var coverUrlString: String?
    /// Persisted TTS resume position
    var lastTTSChapterIndex: Int = 0
    var lastTTSParagraphIndex: Int = 0
    var lastTTSAudioTime: Double = 0
    /// Book update tracking
    var hasUpdate: Bool = false
    var latestChapterTitle: String?
    var lastCheckedUpdateAt: Date?

    init(
        id: UUID = UUID(),
        title: String,
        author: String = "未知作者",
        bookDescription: String = "",
        folderRelativePath: String,
        coverRelativePath: String? = nil,
        fileFormat: String = "epub",
        fileSize: Int64 = 0,
        addedAt: Date = .now,
        lastReadAt: Date? = nil,
        readingProgress: Double = 0,
        currentChapterIndex: Int = 0,
        currentParagraphIndex: Int = 0,
        totalChapters: Int = 1,
        isPinned: Bool = false,
        groupName: String = "全部",
        readingModeRaw: String = ReadingMode.reflow.rawValue,
        collapsedTOCIdsData: Data? = nil,
        sourceId: UUID? = nil,
        bookUrl: String? = nil,
        tocUrl: String? = nil,
        coverUrlString: String? = nil,
        lastTTSChapterIndex: Int = 0,
        lastTTSParagraphIndex: Int = 0,
        lastTTSAudioTime: Double = 0,
        hasUpdate: Bool = false,
        latestChapterTitle: String? = nil,
        lastCheckedUpdateAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.bookDescription = bookDescription
        self.folderRelativePath = folderRelativePath
        self.coverRelativePath = coverRelativePath
        self.fileFormat = fileFormat
        self.fileSize = fileSize
        self.addedAt = addedAt
        self.lastReadAt = lastReadAt
        self.readingProgress = readingProgress
        self.currentChapterIndex = currentChapterIndex
        self.currentParagraphIndex = currentParagraphIndex
        self.totalChapters = totalChapters
        self.isPinned = isPinned
        self.groupName = groupName
        self.readingModeRaw = readingModeRaw
        self.collapsedTOCIdsData = collapsedTOCIdsData
        self.sourceId = sourceId
        self.bookUrl = bookUrl
        self.tocUrl = tocUrl
        self.coverUrlString = coverUrlString
        self.lastTTSChapterIndex = lastTTSChapterIndex
        self.lastTTSParagraphIndex = lastTTSParagraphIndex
        self.lastTTSAudioTime = lastTTSAudioTime
        self.hasUpdate = hasUpdate
        self.latestChapterTitle = latestChapterTitle
        self.lastCheckedUpdateAt = lastCheckedUpdateAt
    }

    var readingMode: ReadingMode {
        get { ReadingMode(rawValue: readingModeRaw) ?? .reflow }
        set { readingModeRaw = newValue.rawValue }
    }

    var bookDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent(folderRelativePath, isDirectory: true)
    }

    var coverURL: URL? {
        guard let coverRelativePath, !coverRelativePath.isEmpty else { return nil }
        return bookDirectoryURL.appendingPathComponent(coverRelativePath)
    }

    var collapsedTOCIds: Set<String> {
        get {
            guard let data = collapsedTOCIdsData,
                  let decoded = try? JSONDecoder().decode(Set<String>.self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            collapsedTOCIdsData = try? JSONEncoder().encode(newValue)
        }
    }
}

@Model
final class BookGroup {
    @Attribute(.unique) var id: UUID
    var name: String
    var sortOrder: Int
    var createdAt: Date

    init(id: UUID = UUID(), name: String, sortOrder: Int = 0, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

@Model
final class Bookmark {
    @Attribute(.unique) var id: UUID
    var bookId: UUID
    var chapterIndex: Int
    var chapterTitle: String
    var paragraphIndex: Int
    var excerpt: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        bookId: UUID,
        chapterIndex: Int,
        chapterTitle: String,
        paragraphIndex: Int,
        excerpt: String,
        createdAt: Date = .now
    ) {
        self.id = id
        self.bookId = bookId
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.paragraphIndex = paragraphIndex
        self.excerpt = excerpt
        self.createdAt = createdAt
    }
}

@Model
final class ReadingHighlight {
    @Attribute(.unique) var id: UUID
    var bookId: UUID
    var chapterIndex: Int
    var paragraphIndex: Int
    var selectedText: String
    var note: String
    var colorHex: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        bookId: UUID,
        chapterIndex: Int,
        paragraphIndex: Int,
        selectedText: String,
        note: String = "",
        colorHex: String = "#F5C242",
        createdAt: Date = .now
    ) {
        self.id = id
        self.bookId = bookId
        self.chapterIndex = chapterIndex
        self.paragraphIndex = paragraphIndex
        self.selectedText = selectedText
        self.note = note
        self.colorHex = colorHex
        self.createdAt = createdAt
    }
}

@Model
final class ReadingSession {
    @Attribute(.unique) var id: UUID
    var bookId: UUID
    var bookTitle: String
    var durationSeconds: Int
    var startedAt: Date

    init(
        id: UUID = UUID(),
        bookId: UUID,
        bookTitle: String,
        durationSeconds: Int,
        startedAt: Date = .now
    ) {
        self.id = id
        self.bookId = bookId
        self.bookTitle = bookTitle
        self.durationSeconds = durationSeconds
        self.startedAt = startedAt
    }
}

@Model
final class BookSource {
    @Attribute(.unique) var id: UUID
    var name: String
    var url: String
    var group: String
    var isEnabled: Bool
    var searchPath: String
    var createdAt: Date

    // Full Legado v3 rule storage
    var bookSourceType: Int = 0
    var bookSourceComment: String = ""
    var headerJSON: String = ""
    var exploreUrl: String = ""
    var ruleSearchJSON: String = ""
    var ruleExploreJSON: String = ""
    var ruleBookInfoJSON: String = ""
    var ruleTocJSON: String = ""
    var ruleContentJSON: String = ""
    var lastCheckTime: Date?
    var lastCheckLatencyMs: Int?

    init(
        id: UUID = UUID(),
        name: String,
        url: String,
        group: String = "文学",
        isEnabled: Bool = true,
        searchPath: String = "/search?q={key}",
        createdAt: Date = .now,
        bookSourceType: Int = 0,
        bookSourceComment: String = "",
        headerJSON: String = "",
        exploreUrl: String = "",
        ruleSearchJSON: String = "",
        ruleExploreJSON: String = "",
        ruleBookInfoJSON: String = "",
        ruleTocJSON: String = "",
        ruleContentJSON: String = "",
        lastCheckTime: Date? = nil,
        lastCheckLatencyMs: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.group = group
        self.isEnabled = isEnabled
        self.searchPath = searchPath
        self.createdAt = createdAt
        self.bookSourceType = bookSourceType
        self.bookSourceComment = bookSourceComment
        self.headerJSON = headerJSON
        self.exploreUrl = exploreUrl
        self.ruleSearchJSON = ruleSearchJSON
        self.ruleExploreJSON = ruleExploreJSON
        self.ruleBookInfoJSON = ruleBookInfoJSON
        self.ruleTocJSON = ruleTocJSON
        self.ruleContentJSON = ruleContentJSON
        self.lastCheckTime = lastCheckTime
        self.lastCheckLatencyMs = lastCheckLatencyMs
    }
}

@Model
final class BookList {
    @Attribute(.unique) var id: UUID
    var title: String
    var summary: String
    var coverColorHex: String
    var isBuiltIn: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        summary: String = "",
        coverColorHex: String = "#FF6B35",
        isBuiltIn: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.coverColorHex = coverColorHex
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

@Model
final class BookListItem {
    @Attribute(.unique) var id: UUID
    var bookListId: UUID
    var title: String
    var author: String
    var intro: String
    var bookUrl: String?
    var sourceName: String
    var sourceUrl: String?
    var coverUrl: String?
    var sortOrder: Int
    var addedAt: Date

    init(
        id: UUID = UUID(),
        bookListId: UUID,
        title: String,
        author: String = "未知作者",
        intro: String = "",
        bookUrl: String? = nil,
        sourceName: String = "",
        sourceUrl: String? = nil,
        coverUrl: String? = nil,
        sortOrder: Int = 0,
        addedAt: Date = .now
    ) {
        self.id = id
        self.bookListId = bookListId
        self.title = title
        self.author = author
        self.intro = intro
        self.bookUrl = bookUrl
        self.sourceName = sourceName
        self.sourceUrl = sourceUrl
        self.coverUrl = coverUrl
        self.sortOrder = sortOrder
        self.addedAt = addedAt
    }
}

@Model
final class ReplaceRule {
    @Attribute(.unique) var id: UUID
    var name: String
    var pattern: String
    var replacement: String
    var isRegex: Bool
    var isEnabled: Bool
    /// Empty string = global; otherwise matches book title or source name
    var scope: String
    var isBuiltIn: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        replacement: String = "",
        isRegex: Bool = true,
        isEnabled: Bool = true,
        scope: String = "",
        isBuiltIn: Bool = false,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.isEnabled = isEnabled
        self.scope = scope
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
    }
}
