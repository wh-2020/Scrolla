import Foundation

struct AggregatedSearchResult: Identifiable, Hashable, Sendable {
    var id: String { primary.id }
    let primary: LegadoSearchResult
    let alternatives: [LegadoSearchResult]
    let relevanceScore: Double

    var sourceCount: Int { 1 + alternatives.count }
}

enum SearchRankingEngine {
    static func normalizeAuthor(_ author: String) -> String {
        var cleaned = author.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["作者：", "作者:", "著：", "著:"] {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
            }
        }
        if cleaned.hasSuffix("著") && cleaned.count > 1 {
            cleaned = String(cleaned.dropLast())
        }
        return normalize(cleaned)
    }

    static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
    }

    /// Computes a rich relevance score combining exact/prefix/substring, ordered subsequence,
    /// character bigram Dice coefficient, Levenshtein distance, metadata completeness, and source speed.
    static func score(
        query: String,
        title: String,
        author: String,
        intro: String = "",
        hasCover: Bool = false,
        hasLastChapter: Bool = false,
        sourceLatencyMs: Int? = nil
    ) -> Double {
        let q = normalize(query)
        let t = normalize(title)
        let a = normalize(author)
        guard !q.isEmpty else { return 0 }

        var total: Double = 0

        if t == q {
            total += 1000
        } else if t.hasPrefix(q) {
            total += 520 + max(0, 40 - Double(t.count - q.count))
        } else if let range = t.range(of: q) {
            let offset = t.distance(from: t.startIndex, to: range.lowerBound)
            total += 280 + max(0, 30 - Double(offset) * 2)
        } else if isSubsequence(q, of: t) {
            total += 150
        }

        // Character bigram Dice similarity (great for Chinese & English partial matches)
        let dice = bigramDice(q, t)
        total += dice * 140

        // Normalized Levenshtein similarity for short/medium titles
        if max(q.count, t.count) <= 32 {
            let levSim = normalizedLevenshteinSimilarity(q, t)
            total += levSim * 90
        }

        // Author match (supports searching by author name)
        let normAuthor = normalizeAuthor(author)
        if normAuthor == q {
            total += 380
        } else if normAuthor.contains(q) {
            total += 240
        } else {
            total += bigramDice(q, normAuthor) * 80
        }

        // Intro match
        if !intro.isEmpty, normalize(intro).contains(q) {
            total += 25
        }

        // Metadata completeness & source speed
        if hasCover { total += 15 }
        if hasLastChapter { total += 15 }
        if let ms = sourceLatencyMs, ms > 0 {
            total += max(0, 30.0 - Double(ms) / 100.0)
        }

        return total
    }

    /// Aggregates results from multiple book sources by normalized (title, author)
    /// and sorts by highest relevance score descending.
    static func aggregateAndRank(
        results: [LegadoSearchResult],
        query: String,
        latencyBySourceId: [UUID: Int] = [:]
    ) -> [AggregatedSearchResult] {
        var scored: [(result: LegadoSearchResult, score: Double)] = results.map { item in
            let s = score(
                query: query,
                title: item.title,
                author: item.author,
                intro: item.intro,
                hasCover: item.coverUrl != nil,
                hasLastChapter: !item.lastChapter.isEmpty,
                sourceLatencyMs: latencyBySourceId[item.sourceId]
            )
            return (item, s)
        }
        scored.sort { $0.score > $1.score }

        var buckets: [String: [(result: LegadoSearchResult, score: Double)]] = [:]
        var orderedKeys: [String] = []
        var titleToKey: [String: String] = [:]

        for entry in scored {
            let normTitle = normalize(entry.result.title)
            let normAuthor = normalizeAuthor(entry.result.author)
            let isUnknownAuthor = normAuthor.isEmpty || normAuthor == "未知作者" || normAuthor == "佚名"

            let key: String
            if isUnknownAuthor, let existingKey = titleToKey[normTitle] {
                key = existingKey
            } else {
                let candidateKey = "\(normTitle)|\(isUnknownAuthor ? "" : normAuthor)"
                if !isUnknownAuthor, let unknownKey = titleToKey[normTitle], unknownKey.hasSuffix("|"), buckets[unknownKey] != nil {
                    // Upgrade existing unknown-author bucket to this real-author key
                    let oldEntries = buckets.removeValue(forKey: unknownKey) ?? []
                    buckets[candidateKey] = (buckets[candidateKey] ?? []) + oldEntries
                    if let idx = orderedKeys.firstIndex(of: unknownKey) {
                        orderedKeys[idx] = candidateKey
                    }
                    titleToKey[normTitle] = candidateKey
                    key = candidateKey
                } else {
                    key = candidateKey
                    if titleToKey[normTitle] == nil {
                        titleToKey[normTitle] = key
                    }
                }
            }

            if buckets[key] == nil {
                orderedKeys.append(key)
                buckets[key] = [entry]
            } else {
                if !buckets[key]!.contains(where: { $0.result.sourceId == entry.result.sourceId && $0.result.bookUrl == entry.result.bookUrl }) {
                    buckets[key]!.append(entry)
                }
            }
        }

        return orderedKeys.compactMap { key in
            guard let group = buckets[key], let first = group.first else { return nil }
            let alts = Array(group.dropFirst().map(\.result))
            return AggregatedSearchResult(primary: first.result, alternatives: alts, relevanceScore: first.score)
        }
        .sorted { $0.relevanceScore > $1.relevanceScore }
    }

    static func matchesFuzzy(_ query: String, in candidates: [String]) -> Bool {
        let q = normalize(query)
        guard !q.isEmpty else { return true }
        for text in candidates {
            let t = normalize(text)
            if t.contains(q) || isSubsequence(q, of: t) {
                return true
            }
        }
        return false
    }

    static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var nIdx = needle.startIndex
        for ch in haystack {
            if ch == needle[nIdx] {
                nIdx = needle.index(after: nIdx)
                if nIdx == needle.endIndex {
                    return true
                }
            }
        }
        return false
    }

    static func bigramDice(_ a: String, _ b: String) -> Double {
        let charsA = Array(a)
        let charsB = Array(b)
        guard charsA.count >= 2, charsB.count >= 2 else {
            return (!a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a))) ? 1.0 : 0.0
        }
        var setA: [String: Int] = [:]
        for i in 0..<(charsA.count - 1) {
            let bg = String([charsA[i], charsA[i + 1]])
            setA[bg, default: 0] += 1
        }
        var intersection = 0
        var totalB = charsB.count - 1
        for i in 0..<(charsB.count - 1) {
            let bg = String([charsB[i], charsB[i + 1]])
            if let count = setA[bg], count > 0 {
                intersection += 1
                setA[bg] = count - 1
            }
        }
        let totalA = charsA.count - 1
        return Double(2 * intersection) / Double(totalA + totalB)
    }

    static func normalizedLevenshteinSimilarity(_ a: String, _ b: String) -> Double {
        let arrA = Array(a)
        let arrB = Array(b)
        let m = arrA.count
        let n = arrB.count
        if m == 0 && n == 0 { return 1.0 }
        if m == 0 || n == 0 { return 0.0 }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)
        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = arrA[i - 1] == arrB[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        let dist = prev[n]
        return max(0.0, 1.0 - Double(dist) / Double(max(m, n)))
    }
}
