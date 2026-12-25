import SwiftData
import SwiftUI

struct ChangeSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BookSource.createdAt) private var sources: [BookSource]

    let book: Book
    let currentChapterTitle: String
    let currentChapterIndex: Int
    let onSourceSwitched: ([LegadoChapterItem], Int) -> Void

    @State private var candidates: [LegadoSearchResult] = []
    @State private var isSearching = false
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var isSwitching = false
    @State private var switchingSourceName: String?
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    private var enabledSources: [BookSource] {
        sources
            .filter {
                $0.isEnabled
                    && !$0.ruleSearchJSON.isEmpty
                    && !$0.ruleTocJSON.isEmpty
                    && !$0.ruleContentJSON.isEmpty
                    && !($0.lastCheckTime != nil && $0.lastCheckLatencyMs == nil)
            }
            .sorted { ($0.lastCheckLatencyMs ?? 99999) < ($1.lastCheckLatencyMs ?? 99999) }
    }

    var body: some View {
        NavigationStack {
            List {
                if isSearching && totalCount > 0 {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("正在全网检索可用书源 \(completedCount)/\(totalCount)")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Button("停止") {
                                    searchTask?.cancel()
                                    isSearching = false
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            }
                            ProgressView(value: Double(completedCount), total: Double(max(1, totalCount)))
                                .tint(.orange)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !candidates.isEmpty {
                    Section {
                        Button {
                            Task { await smartAutoSwitch() }
                        } label: {
                            HStack {
                                Label("智能一键换源（自动跳过 502/404 失效源）", systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Spacer()
                                if isSwitching { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(isSwitching)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    if candidates.isEmpty && !isSearching {
                        ContentUnavailableView(
                            "暂未找到其他可用书源",
                            systemImage: "arrow.triangle.2.circlepath",
                            description: Text("请确认已在「发现 → 书源管理」导入并启用足够书源。")
                        )
                    } else {
                        ForEach(candidates) { item in
                            let isCurrent = item.sourceId == book.sourceId
                            Button {
                                Task { await switchToSource(item) }
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(item.sourceName)
                                                .font(.headline)
                                                .foregroundStyle(.primary)
                                            if isCurrent {
                                                Text("当前源")
                                                    .font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.orange.opacity(0.16), in: Capsule())
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                        Text("\(item.title) · \(item.author)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if !item.lastChapter.isEmpty {
                                            Text("最新：\(item.lastChapter)")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if isSwitching && switchingSourceName == item.sourceName {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .disabled(isSwitching)
                        }
                    }
                } header: {
                    Text("可用书源 (\(candidates.count))")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("换源 · \(book.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        searchTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        startSearch()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isSearching || isSwitching)
                }
            }
            .onAppear {
                if candidates.isEmpty {
                    startSearch()
                }
            }
            .onDisappear {
                searchTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
    }

    private func startSearch() {
        searchTask?.cancel()
        let activeSources = enabledSources.map(\.snapshot)
        guard !activeSources.isEmpty else { return }

        let targetTitle = book.title
        let normTargetTitle = SearchRankingEngine.normalize(targetTitle)
        isSearching = true
        completedCount = 0
        totalCount = activeSources.count
        candidates = []
        errorMessage = nil

        searchTask = Task {
            await withTaskGroup(of: (UUID, [LegadoSearchResult], Bool).self) { group in
                var nextIdx = 0
                for i in 0..<min(8, activeSources.count) {
                    let src = activeSources[i]
                    group.addTask {
                        await Task.detached(priority: .userInitiated) {
                            do {
                                let res = try await LegadoSourceEngine.search(source: src, key: targetTitle, page: 1)
                                return (src.id, res, false)
                            } catch {
                                return (src.id, [], true)
                            }
                        }.value
                    }
                    nextIdx = i + 1
                }

                var localCompleted = 0
                var pendingCandidates = candidates
                var lastUIUpdate = CFAbsoluteTimeGetCurrent()
                var hasPendingSort = false

                for await (srcId, batch, failed) in group {
                    if Task.isCancelled { break }
                    if failed {
                        if BookSourceHealthService.recordFailure(sourceId: srcId),
                           let srcModel = sources.first(where: { $0.id == srcId }) {
                            srcModel.isEnabled = false
                        }
                    } else {
                        BookSourceHealthService.recordSuccess(sourceId: srcId)
                    }
                    localCompleted += 1
                    let matching = batch.filter {
                        let t = SearchRankingEngine.normalize($0.title)
                        return t == normTargetTitle || t.contains(normTargetTitle) || normTargetTitle.contains(t)
                    }
                    if !matching.isEmpty {
                        for m in matching {
                            if !pendingCandidates.contains(where: { $0.sourceId == m.sourceId && $0.bookUrl == m.bookUrl }) {
                                pendingCandidates.append(m)
                                hasPendingSort = true
                            }
                        }
                    }

                    let now = CFAbsoluteTimeGetCurrent()
                    if hasPendingSort && (now - lastUIUpdate >= 0.25 || localCompleted == activeSources.count) {
                        lastUIUpdate = now
                        hasPendingSort = false
                        pendingCandidates.sort { lhs, rhs in
                            let lExact = SearchRankingEngine.normalize(lhs.title) == normTargetTitle
                            let rExact = SearchRankingEngine.normalize(rhs.title) == normTargetTitle
                            if lExact != rExact { return lExact }
                            return !lhs.lastChapter.isEmpty && rhs.lastChapter.isEmpty
                        }
                        candidates = pendingCandidates
                        completedCount = localCompleted
                    } else if localCompleted % 4 == 0 || localCompleted == activeSources.count {
                        completedCount = localCompleted
                    }

                    if nextIdx < activeSources.count {
                        let src = activeSources[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            await Task.detached(priority: .userInitiated) {
                                do {
                                    let res = try await LegadoSourceEngine.search(source: src, key: targetTitle, page: 1)
                                    return (src.id, res, false)
                                } catch {
                                    return (src.id, [], true)
                                }
                            }.value
                        }
                    }
                }

                if hasPendingSort, !Task.isCancelled {
                    pendingCandidates.sort { lhs, rhs in
                        let lExact = SearchRankingEngine.normalize(lhs.title) == normTargetTitle
                        let rExact = SearchRankingEngine.normalize(rhs.title) == normTargetTitle
                        if lExact != rExact { return lExact }
                        return !lhs.lastChapter.isEmpty && rhs.lastChapter.isEmpty
                    }
                    candidates = pendingCandidates
                }
                completedCount = localCompleted
            }
            isSearching = false
        }
    }

    private func smartAutoSwitch() async {
        let tryList = candidates.filter { $0.sourceId != book.sourceId }
        for item in tryList.prefix(6) {
            await switchToSource(item)
            if errorMessage == nil {
                return
            }
        }
    }

    private func switchToSource(_ item: LegadoSearchResult) async {
        searchTask?.cancel()
        isSearching = false
        guard let source = sources.first(where: { $0.id == item.sourceId }) else { return }
        isSwitching = true
        switchingSourceName = item.sourceName
        errorMessage = nil
        defer {
            isSwitching = false
            switchingSourceName = nil
        }

        let snap = source.snapshot
        let dir = book.bookDirectoryURL
        do {
            let (info, toc) = try await Task.detached(priority: .userInitiated) {
                let info = try await LegadoSourceEngine.fetchBookInfo(
                    source: snap,
                    bookUrl: item.bookUrl,
                    fallbackTitle: item.title,
                    fallbackAuthor: item.author
                )
                let toc = try await LegadoSourceEngine.fetchTOC(source: snap, tocUrl: info.tocUrl)
                return (info, toc)
            }.value

            guard !toc.isEmpty else {
                source.lastCheckTime = .now
                source.lastCheckLatencyMs = nil
                candidates.removeAll { $0.id == item.id }
                errorMessage = "「\(item.sourceName)」未解析到章节目录，已自动过滤，请选择其他书源。"
                return
            }

            // Clear old cached chapter files so new source chapters are fetched cleanly
            let chaptersDir = dir.appendingPathComponent("chapters", isDirectory: true)
            try? FileManager.default.removeItem(at: chaptersDir)
            try? FileManager.default.createDirectory(at: chaptersDir, withIntermediateDirectories: true)
            try OnlineBookCacheService.saveTOC(toc, to: dir)

            book.sourceId = source.id
            book.bookUrl = item.bookUrl
            book.tocUrl = info.tocUrl
            book.totalChapters = toc.count
            book.latestChapterTitle = toc.last?.title
            if let newCover = info.coverUrl ?? item.coverUrl, !newCover.isEmpty {
                book.coverUrlString = newCover
            }

            let matchedIndex = Self.matchChapterIndex(
                currentTitle: currentChapterTitle,
                fallbackIndex: currentChapterIndex,
                in: toc
            )
            onSourceSwitched(toc, matchedIndex)
            dismiss()
        } catch {
            source.lastCheckTime = .now
            source.lastCheckLatencyMs = nil
            candidates.removeAll { $0.id == item.id }
            errorMessage = "「\(item.sourceName)」不可用（\(error.localizedDescription)），已过滤，请尝试其他书源。"
        }
    }

    static func matchChapterIndex(currentTitle: String, fallbackIndex: Int, in toc: [LegadoChapterItem]) -> Int {
        guard !toc.isEmpty else { return 0 }
        let normCurrent = SearchRankingEngine.normalize(currentTitle)
        if !normCurrent.isEmpty {
            if let exact = toc.firstIndex(where: { SearchRankingEngine.normalize($0.title) == normCurrent }) {
                return exact
            }
            if let partial = toc.firstIndex(where: {
                let t = SearchRankingEngine.normalize($0.title)
                return !t.isEmpty && (t.contains(normCurrent) || normCurrent.contains(t))
            }) {
                return partial
            }
        }
        return max(0, min(fallbackIndex, toc.count - 1))
    }
}
