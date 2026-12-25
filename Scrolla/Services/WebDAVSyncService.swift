import Foundation
import SwiftData
import UIKit

struct ScrollaBackupPayload: Codable, Sendable {
    var version: Int = 1
    var createdAt: Date
    var deviceName: String
    var books: [BookBackupRecord]
    var bookmarks: [BookmarkBackupRecord]
    var highlights: [HighlightBackupRecord]
    var bookSources: [LegadoBookSourceDTO]
    var replaceRules: [ReplaceRuleBackupRecord]
    var bookLists: [BookListBackupRecord]
}

struct BookBackupRecord: Codable, Sendable {
    var title: String
    var author: String
    var fileFormat: String
    var readingProgress: Double
    var currentChapterIndex: Int
    var currentParagraphIndex: Int
    var lastTTSChapterIndex: Int
    var lastTTSParagraphIndex: Int
    var groupName: String
    var isPinned: Bool
    var bookUrl: String?
    var tocUrl: String?
    var coverUrlString: String?
}

struct BookmarkBackupRecord: Codable, Sendable {
    var bookTitle: String
    var chapterIndex: Int
    var chapterTitle: String
    var paragraphIndex: Int
    var excerpt: String
    var createdAt: Date
}

struct HighlightBackupRecord: Codable, Sendable {
    var bookTitle: String
    var chapterIndex: Int
    var paragraphIndex: Int
    var selectedText: String
    var note: String
    var colorHex: String
    var createdAt: Date
}

struct ReplaceRuleBackupRecord: Codable, Sendable {
    var name: String
    var pattern: String
    var replacement: String
    var isRegex: Bool
    var isEnabled: Bool
    var scope: String
}

struct BookListBackupRecord: Codable, Sendable {
    var title: String
    var summary: String
    var coverColorHex: String
    var items: [BookListItemBackupRecord]
}

struct BookListItemBackupRecord: Codable, Sendable {
    var title: String
    var author: String
    var intro: String
    var bookUrl: String?
    var sourceName: String
}

struct WebDAVBackupFile: Identifiable, Hashable, Sendable {
    var id: String { href }
    let name: String
    let href: String
    let contentLength: Int64?
}

enum WebDAVError: LocalizedError {
    case invalidURL
    case httpError(Int)
    case emptyCredentials

    var errorDescription: String? {
        switch self {
        case .invalidURL: "无效的 WebDAV 服务器地址"
        case .httpError(let code): "WebDAV 请求失败 (HTTP \(code))"
        case .emptyCredentials: "请先填写 WebDAV 服务器地址"
        }
    }
}

enum WebDAVSyncService {
    private static let backupFolderName = "Scrolla"
    private static let propfindRequestBody = Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <D:propfind xmlns:D="DAV:">
      <D:prop>
        <D:resourcetype/>
        <D:getcontentlength/>
        <D:getlastmodified/>
      </D:prop>
    </D:propfind>
    """.utf8)

    private static let redirectDelegate = WebDAVRedirectDelegate()
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config, delegate: redirectDelegate, delegateQueue: nil)
    }()

    static func testConnection(serverURL: String, username: String, password: String) async throws -> Int {
        guard let url = normalizedBaseURL(serverURL) else { throw WebDAVError.invalidURL }
        let status = try await sendPropfind(url: url, depth: "0", username: username, password: password)
        if (200...299).contains(status) || status == 207 {
            return status
        }

        // 部分 WebDAV 服务端/反向代理对末尾斜杠敏感，或在根路径禁用 PROPFIND（返回 405）
        if status == 405 {
            if let exactURL = exactNormalizedURL(serverURL), exactURL != url {
                let exactStatus = try await sendPropfind(url: exactURL, depth: "0", username: username, password: password)
                if (200...299).contains(exactStatus) || exactStatus == 207 {
                    return exactStatus
                }
            }

            let optionsReq = makeRequest(url: url, method: "OPTIONS", username: username, password: password)
            if let (_, optResp) = try? await session.data(for: optionsReq),
               let optHTTP = optResp as? HTTPURLResponse,
               (200...299).contains(optHTTP.statusCode) {
                let davHeader = optHTTP.value(forHTTPHeaderField: "DAV") ?? ""
                let allowHeader = (optHTTP.value(forHTTPHeaderField: "Allow") ?? "").uppercased()
                if !davHeader.isEmpty || allowHeader.contains("PROPFIND") || allowHeader.contains("PUT") || allowHeader.contains("MKCOL") {
                    return optHTTP.statusCode
                }
            }

            let folderURL = url.appendingPathComponent(backupFolderName, isDirectory: true)
            let folderStatus = try await sendPropfind(url: folderURL, depth: "0", username: username, password: password)
            if (200...299).contains(folderStatus) || folderStatus == 207 || folderStatus == 404 {
                return folderStatus == 404 ? 200 : folderStatus
            }
        }

        throw WebDAVError.httpError(status)
    }

    private static func sendPropfind(url: URL, depth: String, username: String, password: String) async throws -> Int {
        var request = makeRequest(url: url, method: "PROPFIND", username: username, password: password)
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = propfindRequestBody
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.httpError(0) }
        return http.statusCode
    }

    static func uploadBackup(
        _ payload: ScrollaBackupPayload,
        serverURL: String,
        username: String,
        password: String,
        filename: String = "scrolla-backup-latest.json"
    ) async throws {
        guard let baseURL = normalizedBaseURL(serverURL) else { throw WebDAVError.invalidURL }
        let folderURL = baseURL.appendingPathComponent(backupFolderName, isDirectory: true)
        await createDirectoryIfNeeded(url: folderURL, username: username, password: password)

        let fileURL = folderURL.appendingPathComponent(filename)
        var request = makeRequest(url: fileURL, method: "PUT", username: username, password: password)
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        request.httpBody = try encoder.encode(payload)

        let (_, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) && http.statusCode != 201 && http.statusCode != 204 {
            throw WebDAVError.httpError(http.statusCode)
        }
    }

    static func listBackups(serverURL: String, username: String, password: String) async throws -> [WebDAVBackupFile] {
        guard let baseURL = normalizedBaseURL(serverURL) else { throw WebDAVError.invalidURL }
        let folderURL = baseURL.appendingPathComponent(backupFolderName, isDirectory: true)
        var request = makeRequest(url: folderURL, method: "PROPFIND", username: username, password: password)
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = propfindRequestBody

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 {
                return []
            }
            if !(200...299).contains(http.statusCode) && http.statusCode != 207 {
                throw WebDAVError.httpError(http.statusCode)
            }
        }

        let xml = String(data: data, encoding: .utf8) ?? ""
        return parsePropfindBackups(xml: xml, baseURL: baseURL)
    }

    static func downloadBackup(
        href: String,
        serverURL: String,
        username: String,
        password: String
    ) async throws -> ScrollaBackupPayload {
        guard let baseURL = normalizedBaseURL(serverURL) else { throw WebDAVError.invalidURL }
        let targetURL: URL
        if href.hasPrefix("http://") || href.hasPrefix("https://"), let full = URL(string: href) {
            targetURL = full
        } else if let resolved = URL(string: href, relativeTo: baseURL)?.absoluteURL {
            targetURL = resolved
        } else {
            throw WebDAVError.invalidURL
        }

        let request = makeRequest(url: targetURL, method: "GET", username: username, password: password)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WebDAVError.httpError(http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ScrollaBackupPayload.self, from: data)
    }

    @MainActor
    static func exportPayload(from context: ModelContext) -> ScrollaBackupPayload {
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        let bookmarks = (try? context.fetch(FetchDescriptor<Bookmark>())) ?? []
        let highlights = (try? context.fetch(FetchDescriptor<ReadingHighlight>())) ?? []
        let sources = (try? context.fetch(FetchDescriptor<BookSource>())) ?? []
        let rules = (try? context.fetch(FetchDescriptor<ReplaceRule>())) ?? []
        let lists = (try? context.fetch(FetchDescriptor<BookList>())) ?? []
        let listItems = (try? context.fetch(FetchDescriptor<BookListItem>())) ?? []

        let bookTitleById = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0.title) })

        return ScrollaBackupPayload(
            createdAt: .now,
            deviceName: UIDevice.current.name,
            books: books.map {
                BookBackupRecord(
                    title: $0.title,
                    author: $0.author,
                    fileFormat: $0.fileFormat,
                    readingProgress: $0.readingProgress,
                    currentChapterIndex: $0.currentChapterIndex,
                    currentParagraphIndex: $0.currentParagraphIndex,
                    lastTTSChapterIndex: $0.lastTTSChapterIndex,
                    lastTTSParagraphIndex: $0.lastTTSParagraphIndex,
                    groupName: $0.groupName,
                    isPinned: $0.isPinned,
                    bookUrl: $0.bookUrl,
                    tocUrl: $0.tocUrl,
                    coverUrlString: $0.coverUrlString
                )
            },
            bookmarks: bookmarks.compactMap { bm in
                guard let title = bookTitleById[bm.bookId] else { return nil }
                return BookmarkBackupRecord(
                    bookTitle: title,
                    chapterIndex: bm.chapterIndex,
                    chapterTitle: bm.chapterTitle,
                    paragraphIndex: bm.paragraphIndex,
                    excerpt: bm.excerpt,
                    createdAt: bm.createdAt
                )
            },
            highlights: highlights.compactMap { hl in
                guard let title = bookTitleById[hl.bookId] else { return nil }
                return HighlightBackupRecord(
                    bookTitle: title,
                    chapterIndex: hl.chapterIndex,
                    paragraphIndex: hl.paragraphIndex,
                    selectedText: hl.selectedText,
                    note: hl.note,
                    colorHex: hl.colorHex,
                    createdAt: hl.createdAt
                )
            },
            bookSources: sources.map { $0.toDTO() },
            replaceRules: rules.map {
                ReplaceRuleBackupRecord(
                    name: $0.name,
                    pattern: $0.pattern,
                    replacement: $0.replacement,
                    isRegex: $0.isRegex,
                    isEnabled: $0.isEnabled,
                    scope: $0.scope
                )
            },
            bookLists: lists.map { list in
                let items = listItems
                    .filter { $0.bookListId == list.id }
                    .map {
                        BookListItemBackupRecord(
                            title: $0.title,
                            author: $0.author,
                            intro: $0.intro,
                            bookUrl: $0.bookUrl,
                            sourceName: $0.sourceName
                        )
                    }
                return BookListBackupRecord(
                    title: list.title,
                    summary: list.summary,
                    coverColorHex: list.coverColorHex,
                    items: items
                )
            }
        )
    }

    @MainActor
    static func restorePayload(_ payload: ScrollaBackupPayload, into context: ModelContext) -> (booksUpdated: Int, sourcesAdded: Int, rulesAdded: Int) {
        let localBooks = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        let localSources = (try? context.fetch(FetchDescriptor<BookSource>())) ?? []
        let localRules = (try? context.fetch(FetchDescriptor<ReplaceRule>())) ?? []
        let localLists = (try? context.fetch(FetchDescriptor<BookList>())) ?? []

        var booksUpdated = 0
        for rec in payload.books {
            if let existing = localBooks.first(where: { $0.title == rec.title && $0.author == rec.author }) {
                existing.readingProgress = max(existing.readingProgress, rec.readingProgress)
                existing.currentChapterIndex = rec.currentChapterIndex
                existing.currentParagraphIndex = rec.currentParagraphIndex
                existing.lastTTSChapterIndex = rec.lastTTSChapterIndex
                existing.lastTTSParagraphIndex = rec.lastTTSParagraphIndex
                existing.groupName = rec.groupName
                existing.isPinned = rec.isPinned
                booksUpdated += 1
            }
        }

        var sourcesAdded = 0
        for dto in payload.bookSources {
            guard let name = dto.bookSourceName, let url = dto.bookSourceUrl,
                  !name.isEmpty, !url.isEmpty else { continue }
            if !localSources.contains(where: { $0.url == url && $0.name == name }) {
                let src = BookSource(name: name, url: url, group: dto.bookSourceGroup ?? "云端恢复", isEnabled: dto.enabled ?? true)
                src.applyDTO(dto)
                context.insert(src)
                sourcesAdded += 1
            }
        }

        var rulesAdded = 0
        for r in payload.replaceRules {
            if !localRules.contains(where: { $0.pattern == r.pattern && $0.scope == r.scope }) {
                context.insert(
                    ReplaceRule(
                        name: r.name,
                        pattern: r.pattern,
                        replacement: r.replacement,
                        isRegex: r.isRegex,
                        isEnabled: r.isEnabled,
                        scope: r.scope
                    )
                )
                rulesAdded += 1
            }
        }

        for listRec in payload.bookLists {
            if !localLists.contains(where: { $0.title == listRec.title }) {
                let list = BookList(title: listRec.title, summary: listRec.summary, coverColorHex: listRec.coverColorHex)
                context.insert(list)
                for (idx, item) in listRec.items.enumerated() {
                    context.insert(
                        BookListItem(
                            bookListId: list.id,
                            title: item.title,
                            author: item.author,
                            intro: item.intro,
                            bookUrl: item.bookUrl,
                            sourceName: item.sourceName,
                            sortOrder: idx
                        )
                    )
                }
            }
        }

        return (booksUpdated, sourcesAdded, rulesAdded)
    }

    @MainActor
    static func performAutoBackupIfEnabled(context: ModelContext) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "webdav.autoBackup") else { return }
        let serverURL = defaults.string(forKey: "webdav.serverURL") ?? ""
        let username = defaults.string(forKey: "webdav.username") ?? ""
        let password = KeychainService.loadWebDAVPassword() ?? ""
        guard !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let payload = exportPayload(from: context)
        Task.detached(priority: .utility) {
            try? await uploadBackup(payload, serverURL: serverURL, username: username, password: password)
            await MainActor.run {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "webdav.lastBackupAt")
            }
        }
    }

    // MARK: - Helpers

    private static func normalizedBaseURL(_ raw: String) -> URL? {
        guard var trimmed = rawURLString(raw) else { return nil }
        if !trimmed.hasSuffix("/") { trimmed += "/" }
        return URL(string: trimmed)
    }

    private static func exactNormalizedURL(_ raw: String) -> URL? {
        guard let trimmed = rawURLString(raw) else { return nil }
        return URL(string: trimmed)
    }

    private static func rawURLString(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        return trimmed
    }

    private static func makeRequest(url: URL, method: String, username: String, password: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 18
        request.setValue("Scrolla/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/xml, text/xml, */*", forHTTPHeaderField: "Accept")
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanUser.isEmpty {
            let token = Data("\(cleanUser):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func createDirectoryIfNeeded(url: URL, username: String, password: String) async {
        let req = makeRequest(url: url, method: "MKCOL", username: username, password: password)
        _ = try? await session.data(for: req)
    }

    static func parsePropfindBackups(xml: String, baseURL: URL) -> [WebDAVBackupFile] {
        let pattern = #"<(?:[a-zA-Z0-9]+:)?href[^>]*>([^<]+)</(?:[a-zA-Z0-9]+:)?href>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(xml.startIndex..., in: xml)
        var seen: Set<String> = []
        var files: [WebDAVBackupFile] = []

        for match in regex.matches(in: xml, range: nsRange) {
            guard let range = Range(match.range(at: 1), in: xml) else { continue }
            let href = String(xml[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard href.lowercased().hasSuffix(".json") else { continue }
            let decodedName = (URL(string: href)?.lastPathComponent ?? href).removingPercentEncoding ?? href
            guard !seen.contains(href) else { continue }
            seen.insert(href)
            files.append(WebDAVBackupFile(name: decodedName, href: href, contentLength: nil))
        }
        return files.sorted { $0.name > $1.name }
    }
}

private final class WebDAVRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if let original = task.originalRequest {
            // 防止 301/302 重定向时 URLSession 将 PROPFIND / PUT / MKCOL 降级为 GET 并丢弃鉴权头
            if let method = original.httpMethod, !method.isEmpty {
                redirected.httpMethod = method
            }
            if redirected.httpBody == nil, let body = original.httpBody {
                redirected.httpBody = body
            }
            for header in ["Authorization", "Depth", "Content-Type", "User-Agent", "Accept"] {
                if redirected.value(forHTTPHeaderField: header) == nil,
                   let value = original.value(forHTTPHeaderField: header) {
                    redirected.setValue(value, forHTTPHeaderField: header)
                }
            }
        }
        completionHandler(redirected)
    }
}
