import Foundation

enum OnlineBookCacheService {
    static func createBookDirectory(bookId: UUID) throws -> (relativePath: String, directoryURL: URL) {
        let relative = "Books/\(bookId.uuidString)"
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("chapters", isDirectory: true), withIntermediateDirectories: true)
        return (relative, dir)
    }

    static func saveTOC(_ items: [LegadoChapterItem], to bookDir: URL) throws {
        let data = try JSONEncoder().encode(items)
        try data.write(to: bookDir.appendingPathComponent("toc.json"), options: .atomic)
    }

    static func loadTOC(from bookDir: URL) throws -> [LegadoChapterItem] {
        let data = try Data(contentsOf: bookDir.appendingPathComponent("toc.json"))
        let decoded = try JSONDecoder().decode([LegadoChapterItem].self, from: data)
        let normalized = LegadoSourceEngine.normalizeTOCOrder(decoded)

        let changed = normalized.count != decoded.count
            || zip(normalized, decoded).contains { $0.url != $1.url || $0.title != $1.title }
        if changed {
            migrateCachedChapterFiles(from: decoded, to: normalized, in: bookDir)
            try? saveTOC(normalized, to: bookDir)
            return normalized
        }
        return decoded
    }

    private static func migrateCachedChapterFiles(
        from oldItems: [LegadoChapterItem],
        to newItems: [LegadoChapterItem],
        in bookDir: URL
    ) {
        let fm = FileManager.default
        let chaptersDir = bookDir.appendingPathComponent("chapters", isDirectory: true)
        guard fm.fileExists(atPath: chaptersDir.path) else { return }

        var oldIndexByKey: [String: Int] = [:]
        oldIndexByKey.reserveCapacity(oldItems.count)
        for item in oldItems {
            let key = "\(item.url)|\(item.title)"
            if oldIndexByKey[key] == nil {
                oldIndexByKey[key] = item.index
            }
        }

        let stagingDir = bookDir.appendingPathComponent("chapters_migrating_\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        for newItem in newItems {
            let key = "\(newItem.url)|\(newItem.title)"
            guard let oldIdx = oldIndexByKey[key] else { continue }
            let srcURL = chaptersDir.appendingPathComponent("\(oldIdx).json")
            if fm.fileExists(atPath: srcURL.path) {
                let dstURL = stagingDir.appendingPathComponent("\(newItem.index).json")
                try? fm.copyItem(at: srcURL, to: dstURL)
            }
        }

        try? fm.removeItem(at: chaptersDir)
        try? fm.moveItem(at: stagingDir, to: chaptersDir)
    }

    static func saveChapterParagraphs(_ paragraphs: [String], chapterIndex: Int, to bookDir: URL) throws {
        let chaptersDir = bookDir.appendingPathComponent("chapters", isDirectory: true)
        try FileManager.default.createDirectory(at: chaptersDir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(paragraphs)
        try data.write(to: chaptersDir.appendingPathComponent("\(chapterIndex).json"), options: .atomic)
    }

    static func loadChapterParagraphs(chapterIndex: Int, from bookDir: URL) -> [String]? {
        let fileURL = bookDir.appendingPathComponent("chapters/\(chapterIndex).json")
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return nil
        }
        if decoded.contains(where: { $0.count > 260 }) {
            let reformatted = LegadoSourceEngine.reformatParagraphs(decoded)
            if reformatted != decoded {
                try? saveChapterParagraphs(reformatted, chapterIndex: chapterIndex, to: bookDir)
                return reformatted
            }
        }
        return decoded
    }

    static func buildParsedOnlineBook(
        bookDir: URL,
        title: String,
        author: String,
        description: String,
        coverRelativePath: String?,
        tocItems: [LegadoChapterItem]
    ) -> ParsedEPUB {
        let chapters: [EPUBChapter] = tocItems.map { item in
            let fileURL = bookDir.appendingPathComponent("chapters/\(item.index).json")
            return EPUBChapter(
                id: item.id,
                index: item.index,
                title: item.title,
                href: item.url,
                fileURL: fileURL,
                paragraphs: []
            )
        }

        let toc = tocItems.map { item in
            EPUBTOCItem(
                id: item.id,
                title: item.title,
                href: item.url,
                spineIndex: item.index
            )
        }

        let metadata = EPUBMetadata(
            title: title,
            author: author,
            description: description,
            language: "zh",
            coverRelativePath: coverRelativePath
        )

        return ParsedEPUB(
            rootDirectory: bookDir,
            opfDirectory: bookDir,
            metadata: metadata,
            chapters: chapters,
            toc: toc
        )
    }

    static func findExistingBook(title: String, author: String, in books: [Book]) -> Book? {
        let normTitle = SearchRankingEngine.normalize(title)
        let normAuthor = SearchRankingEngine.normalizeAuthor(author)
        let isUnknown = normAuthor.isEmpty || normAuthor == "未知作者" || normAuthor == "佚名"

        return books.first { book in
            guard SearchRankingEngine.normalize(book.title) == normTitle else { return false }
            if isUnknown { return true }
            let bookAuthor = SearchRankingEngine.normalizeAuthor(book.author)
            if bookAuthor.isEmpty || bookAuthor == "未知作者" || bookAuthor == "佚名" { return true }
            return bookAuthor == normAuthor
        }
    }

    static func downloadCoverIfAvailable(from urlString: String?, to bookDir: URL, referer: String? = nil) async -> String? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5
            req.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
            if let referer, !referer.isEmpty {
                req.setValue(referer, forHTTPHeaderField: "Referer")
            }
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), !data.isEmpty else {
                return nil
            }
            let coverURL = bookDir.appendingPathComponent("cover.jpg")
            try data.write(to: coverURL, options: .atomic)
            return "cover.jpg"
        } catch {
            return nil
        }
    }

    static func checkOnlineBookUpdate(
        bookDir: URL,
        tocUrl: String,
        source: BookSourceSnapshot
    ) async -> (updated: Bool, latestTitle: String?, totalCount: Int)? {
        guard let newTOC = try? await LegadoSourceEngine.fetchTOC(source: source, tocUrl: tocUrl),
              !newTOC.isEmpty else {
            return nil
        }
        let oldTOC = (try? loadTOC(from: bookDir)) ?? []
        let latestTitle = newTOC.last?.title
        let hasNew = newTOC.count > oldTOC.count || (latestTitle != nil && latestTitle != oldTOC.last?.title)
        if hasNew {
            try? saveTOC(newTOC, to: bookDir)
        }
        return (hasNew, latestTitle, newTOC.count)
    }
}
