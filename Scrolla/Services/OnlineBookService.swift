import Foundation

struct OnlineBookResult: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let author: String
    let sourceName: String
    let summary: String
    let coverImageURL: URL?
    let epubURL: URL?
    let txtURL: URL?
    let downloadCount: Int
}

enum OnlineBookService {
    /// Searches the real Gutendex (Project Gutenberg) open public-domain book API.
    static func searchGutendex(query: String, languages: String? = nil) async throws -> [OnlineBookResult] {
        var components = URLComponents(string: "https://gutendex.com/books")!
        var items: [URLQueryItem] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "search", value: trimmed))
        }
        if let languages, !languages.isEmpty {
            items.append(URLQueryItem(name: "languages", value: languages))
        }
        if !items.isEmpty {
            components.queryItems = items
        }

        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(GutendexResponse.self, from: data)
        return decoded.results.compactMap { book in
            let epubStr = book.formats["application/epub+zip"]
            let txtStr = book.formats["text/plain; charset=utf-8"]
                ?? book.formats["text/plain; charset=us-ascii"]
                ?? book.formats["text/plain"]
            let coverStr = book.formats["image/jpeg"]

            guard epubStr != nil || txtStr != nil else { return nil }

            let authorName = book.authors.first?.name ?? "佚名"
            let subjects = book.subjects.prefix(3).joined(separator: " · ")

            return OnlineBookResult(
                id: "gutenberg-\(book.id)",
                title: book.title,
                author: authorName,
                sourceName: "Gutendex 公版书库",
                summary: subjects.isEmpty ? "Project Gutenberg 公共领域电子书" : subjects,
                coverImageURL: coverStr.flatMap(URL.init(string:)),
                epubURL: epubStr.flatMap(URL.init(string:)),
                txtURL: txtStr.flatMap(URL.init(string:)),
                downloadCount: book.download_count ?? 0
            )
        }
    }

    /// Downloads an EPUB or TXT file from an online URL into a temporary file and imports it.
    static func downloadAndImport(book: OnlineBookResult) async throws -> (EPUBImportResult, String) {
        let targetURL: URL
        let ext: String
        if let epubURL = book.epubURL {
            targetURL = epubURL
            ext = "epub"
        } else if let txtURL = book.txtURL {
            targetURL = txtURL
            ext = "txt"
        } else {
            throw URLError(.fileDoesNotExist)
        }

        var request = URLRequest(url: targetURL)
        request.timeoutInterval = 45
        let (tempFileURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let fm = FileManager.default
        let namedTempURL = fm.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(sanitizeFilename(book.title)).\(ext)")
        try? fm.removeItem(at: namedTempURL)
        try fm.moveItem(at: tempFileURL, to: namedTempURL)
        defer { try? fm.removeItem(at: namedTempURL) }

        if ext == "epub" {
            let result = try EPUBParserService.importEPUB(from: namedTempURL)
            return (result, "epub")
        } else {
            let result = try TXTParserService.importTXT(from: namedTempURL)
            return (result, "txt")
        }
    }

    /// Imports standard Legado JSON book sources from a remote URL (e.g. GitHub raw / jsDelivr).
    static func importLegadoSources(from urlString: String) async throws -> [LegadoBookSourceDTO] {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try parseLegadoSources(from: data)
    }

    static func parseLegadoSources(from data: Data) throws -> [LegadoBookSourceDTO] {
        let obj = try JSONSerialization.jsonObject(with: data)
        if let rawArray = obj as? [[String: Any]] {
            let decoder = JSONDecoder()
            return rawArray.compactMap { dict in
                guard let itemData = try? JSONSerialization.data(withJSONObject: dict),
                      let dto = try? decoder.decode(LegadoBookSourceDTO.self, from: itemData),
                      !(dto.bookSourceName ?? "").isEmpty,
                      !(dto.bookSourceUrl ?? "").isEmpty else {
                    return nil
                }
                return dto
            }
        }
        if let singleDict = obj as? [String: Any],
           let itemData = try? JSONSerialization.data(withJSONObject: singleDict),
           let single = try? JSONDecoder().decode(LegadoBookSourceDTO.self, from: itemData),
           !(single.bookSourceName ?? "").isEmpty,
           !(single.bookSourceUrl ?? "").isEmpty {
            return [single]
        }
        throw CocoaError(.coderReadCorrupt)
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_")
        return String(cleaned.prefix(40))
    }
}

enum BookSourceHealthService {
    private static let failureCountsKey = "bookSource.failureCounts"
    private static let lastDailyCheckKey = "bookSource.lastDailyCheck"
    private static let lock = NSLock()

    static func recordSuccess(sourceId: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var map = UserDefaults.standard.dictionary(forKey: failureCountsKey) as? [String: Int] ?? [:]
        if map.removeValue(forKey: sourceId.uuidString) != nil {
            UserDefaults.standard.set(map, forKey: failureCountsKey)
        }
    }

    /// Increments failure count for `sourceId`; returns true when consecutive failures reach threshold (>= 3) so the caller can auto-disable it.
    @discardableResult
    static func recordFailure(sourceId: UUID, threshold: Int = 3) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var map = UserDefaults.standard.dictionary(forKey: failureCountsKey) as? [String: Int] ?? [:]
        let key = sourceId.uuidString
        let next = (map[key] ?? 0) + 1
        if next >= threshold {
            map.removeValue(forKey: key)
            UserDefaults.standard.set(map, forKey: failureCountsKey)
            return true
        } else {
            map[key] = next
            UserDefaults.standard.set(map, forKey: failureCountsKey)
            return false
        }
    }

    static func shouldRunDailyCheck(now: Date = .now) -> Bool {
        let last = UserDefaults.standard.double(forKey: lastDailyCheckKey)
        return now.timeIntervalSince1970 - last >= 86400
    }

    static func markDailyCheckCompleted(now: Date = .now) {
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: lastDailyCheckKey)
    }
}

private struct GutendexResponse: Decodable {
    let results: [GutendexBook]
}

private struct GutendexBook: Decodable {
    let id: Int
    let title: String
    let authors: [GutendexAuthor]
    let subjects: [String]
    let formats: [String: String]
    let download_count: Int?
}

private struct GutendexAuthor: Decodable {
    let name: String
}
