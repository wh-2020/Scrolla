import CryptoKit
import Foundation

actor TTSCacheService {
    static let shared = TTSCacheService()

    private let cacheDirectory: URL
    private var writesSinceLastCleanup = 0
    private var lastCleanupDate: Date = .distantPast

    init(directory: URL? = nil) {
        if let directory {
            self.cacheDirectory = directory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            self.cacheDirectory = caches.appendingPathComponent("TTSAudioCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    static func cacheKey(
        bookId: UUID,
        chapterIndex: Int,
        paragraphText: String,
        voiceName: String,
        rate: Double,
        style: String
    ) -> String {
        let raw = "\(bookId.uuidString)|\(chapterIndex)|\(voiceName)|\(String(format: "%.2f", rate))|\(style)|\(paragraphText)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static let cacheTTLDaysKey = "tts.cacheTTLDays"

    private static var configuredTTLDays: Int {
        if UserDefaults.standard.object(forKey: cacheTTLDaysKey) == nil {
            return 7
        }
        return UserDefaults.standard.integer(forKey: cacheTTLDaysKey)
    }

    func cachedAudio(forKey key: String, bookId: UUID? = nil) -> Data? {
        if let bookId {
            let bookURL = cacheDirectory
                .appendingPathComponent(bookId.uuidString, isDirectory: true)
                .appendingPathComponent("\(key).mp3")
            if FileManager.default.fileExists(atPath: bookURL.path) {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: bookURL.path)
                return try? Data(contentsOf: bookURL)
            }
        }
        let fileURL = cacheDirectory.appendingPathComponent("\(key).mp3")
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        // Touch modification date for LRU
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return try? Data(contentsOf: fileURL)
    }

    func storeAudio(_ data: Data, forKey key: String, maxCacheMB: Int, bookId: UUID? = nil) {
        let targetDir: URL
        if let bookId {
            targetDir = cacheDirectory.appendingPathComponent(bookId.uuidString, isDirectory: true)
        } else {
            targetDir = cacheDirectory
        }
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let fileURL = targetDir.appendingPathComponent("\(key).mp3")
        try? data.write(to: fileURL, options: .atomic)
        writesSinceLastCleanup += 1
        let now = Date()
        if writesSinceLastCleanup >= 25 || now.timeIntervalSince(lastCleanupDate) > 300 {
            writesSinceLastCleanup = 0
            lastCleanupDate = now
            enforceLimit(maxBytes: Int64(maxCacheMB) * 1024 * 1024, ttlDays: Self.configuredTTLDays)
        }
    }

    func currentCacheSizeBytes() -> Int64 {
        allAudioFileEntries().reduce(0) { $0 + $1.size }
    }

    func cacheSizesByBook() -> [(bookId: UUID, bytes: Int64)] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ) else {
            return []
        }

        var result: [(bookId: UUID, bytes: Int64)] = []
        for item in items {
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let bookId = UUID(uuidString: item.lastPathComponent) else {
                continue
            }
            let files = (try? fm.contentsOfDirectory(
                at: item,
                includingPropertiesForKeys: [.fileSizeKey],
                options: .skipsHiddenFiles
            )) ?? []
            let total = files.reduce(Int64(0)) { sum, url in
                let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return sum + Int64(sz)
            }
            if total > 0 {
                result.append((bookId, total))
            }
        }
        return result.sorted { $0.bytes > $1.bytes }
    }

    func clearCache(for bookId: UUID) {
        let bookDir = cacheDirectory.appendingPathComponent(bookId.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: bookDir)
    }

    func pruneExpiredAndEnforceLimit(maxCacheMB: Int) {
        enforceLimit(maxBytes: Int64(maxCacheMB) * 1024 * 1024, ttlDays: Self.configuredTTLDays)
    }

    func clearAll() {
        let fm = FileManager.default
        try? fm.removeItem(at: cacheDirectory)
        try? fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    private struct CacheEntry {
        let url: URL
        let size: Int64
        let modifiedAt: Date
    }

    private func allAudioFileEntries() -> [CacheEntry] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: cacheDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var entries: [CacheEntry] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else {
                continue
            }
            entries.append(CacheEntry(
                url: url,
                size: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate ?? .distantPast
            ))
        }
        return entries
    }

    private func enforceLimit(maxBytes: Int64, ttlDays: Int) {
        let fm = FileManager.default
        var entries = allAudioFileEntries()

        // 1. Auto-expire audio older than ttlDays
        if ttlDays > 0 {
            let cutoff = Date().addingTimeInterval(-TimeInterval(ttlDays) * 86400)
            var kept: [CacheEntry] = []
            kept.reserveCapacity(entries.count)
            for entry in entries {
                if entry.modifiedAt < cutoff {
                    try? fm.removeItem(at: entry.url)
                } else {
                    kept.append(entry)
                }
            }
            entries = kept
        }

        guard maxBytes > 0 else { return }
        var totalSize = entries.reduce(0) { $0 + $1.size }
        if totalSize <= maxBytes { return }

        // 2. Sort oldest first (LRU)
        entries.sort { $0.modifiedAt < $1.modifiedAt }
        for entry in entries {
            guard totalSize > maxBytes else { break }
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
        }
    }
}
