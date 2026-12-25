import SwiftData
import SwiftUI

struct DiscoverView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var localBooks: [Book]
    @Query(sort: \BookSource.createdAt) private var sources: [BookSource]

    enum DiscoverTab: Int, CaseIterable {
        case search = 0
        case explore = 1
        case bookLists = 2
    }

    @State private var activeTab: DiscoverTab = .search
    @State private var query = ""
    @State private var rawSearchResults: [LegadoSearchResult] = []
    @State private var aggregatedResults: [AggregatedSearchResult] = []
    @State private var searchPage = 1
    @State private var isSearching = false
    @State private var isLoadingMoreSearch = false
    @State private var completedSourceCount = 0
    @State private var totalSourceCount = 0
    @State private var activeSearchTask: Task<Void, Never>?
    @State private var searchError: String?

    @State private var selectedAggregatedItem: AggregatedSearchResult?
    @State private var exploreResults: [LegadoSearchResult] = []
    @State private var selectedExploreSource: BookSource?
    @State private var selectedExploreCategory: LegadoExploreCategory?
    @State private var selectedExploreTitle: String?
    @State private var explorePage = 1
    @State private var isExploring = false
    @State private var isLoadingMoreExplore = false
    @AppStorage("discover.searchHistory") private var searchHistoryJSON = "[]"

    private var searchHistory: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(searchHistoryJSON.utf8))) ?? []
    }

    private func recordSearchHistory(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = searchHistory.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        if list.count > 8 { list = Array(list.prefix(8)) }
        if let data = try? JSONEncoder().encode(list), let str = String(data: data, encoding: .utf8) {
            searchHistoryJSON = str
        }
    }

    private func clearSearchHistory() {
        searchHistoryJSON = "[]"
    }

    private var enabledLegadoSources: [BookSource] {
        sources
            .filter {
                $0.isEnabled
                    && !$0.ruleSearchJSON.isEmpty
                    && !$0.ruleTocJSON.isEmpty
                    && !$0.ruleContentJSON.isEmpty
                    && !($0.lastCheckTime != nil && $0.lastCheckLatencyMs == nil)
            }
            .sorted { lhs, rhs in
                let lVerified = lhs.lastCheckLatencyMs != nil
                let rVerified = rhs.lastCheckLatencyMs != nil
                if lVerified != rVerified { return lVerified }
                let lNoJS = !lhs.searchPath.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@js:")
                let rNoJS = !rhs.searchPath.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@js:")
                if lNoJS != rNoJS { return lNoJS }
                let lComplete = !lhs.ruleTocJSON.isEmpty && !lhs.ruleContentJSON.isEmpty
                let rComplete = !rhs.ruleTocJSON.isEmpty && !rhs.ruleContentJSON.isEmpty
                if lComplete != rComplete { return lComplete }
                let lMs = lhs.lastCheckLatencyMs ?? 99999
                let rMs = rhs.lastCheckLatencyMs ?? 99999
                if lMs != rMs { return lMs < rMs }
                return lhs.createdAt < rhs.createdAt
            }
    }

    private var latencyMap: [UUID: Int] {
        var map: [UUID: Int] = [:]
        for src in sources {
            if let ms = src.lastCheckLatencyMs {
                map[src.id] = ms
            }
        }
        return map
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("发现频道", selection: $activeTab) {
                    Text("搜书").tag(DiscoverTab.search)
                    Text("书源发现").tag(DiscoverTab.explore)
                    Text("书单").tag(DiscoverTab.bookLists)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 4)
                .padding(.bottom, 6)

                switch activeTab {
                case .search:
                    searchTabContent
                case .explore:
                    exploreTabContent
                case .bookLists:
                    BookListsView { bookTitle in
                        query = bookTitle
                        activeTab = .search
                        startFullSearch()
                    }
                }
            }
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.inline)
            .ttsMiniPlayerBottomInset()
            .searchable(text: $query, prompt: "搜索书名或作者")
            .onSubmit(of: .search) {
                activeTab = .search
                startFullSearch()
            }
            .task {
                await runDailySourceHealthCheckIfNeeded()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        BookSourcesView()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
            }
            .sheet(item: $selectedAggregatedItem) { agg in
                OnlineBookDetailSheet(
                    result: agg.primary,
                    source: sources.first(where: { $0.id == agg.primary.sourceId }),
                    alternativeResults: agg.alternatives,
                    allSources: sources
                )
            }
        }
    }

    private var searchTabContent: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "flame.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text("热门搜索")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["诡秘之主", "凡人修仙传", "爱潜水的乌贼", "斗罗大陆", "宿命之环"], id: \.self) { tag in
                                Button(tag) {
                                    query = tag
                                    startFullSearch()
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.orange.opacity(0.10), in: Capsule())
                                .foregroundStyle(.orange)
                            }
                        }
                    }

                    if !searchHistory.isEmpty && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Divider()
                            .padding(.vertical, 2)

                        HStack {
                            Label("最近搜索", systemImage: "clock")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("清空") {
                                clearSearchHistory()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(searchHistory, id: \.self) { item in
                                    Button(item) {
                                        query = item
                                        startFullSearch()
                                    }
                                    .font(.caption)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                                    .foregroundStyle(.primary)
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowSeparator(.hidden)

            if isSearching && totalSourceCount > 0 {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("正在检索全部书源 \(completedSourceCount)/\(totalSourceCount)")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("已聚合 \(aggregatedResults.count) 本")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("停止") {
                                activeSearchTask?.cancel()
                                isSearching = false
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        }
                        ProgressView(value: Double(completedSourceCount), total: Double(max(1, totalSourceCount)))
                            .tint(.orange)
                    }
                    .padding(.vertical, 4)
                }
            }

            if !matchingLocalBooks.isEmpty {
                Section("书架内匹配 (\(matchingLocalBooks.count))") {
                    ForEach(matchingLocalBooks) { book in
                        HStack(spacing: 12) {
                            BookCoverView(title: book.title, author: book.author, coverURL: book.coverURL, cornerRadius: 6)
                                .frame(width: 44, height: 62)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(book.title)
                                    .font(.headline)
                                Text(book.author)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("已在书架 · 已读 \(Int(book.readingProgress * 100))%")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }

            Section {
                if enabledLegadoSources.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("尚未导入可用书源")
                            .font(.headline)
                        Text("点击右上角「书源管理」导入 Legado JSON 书源后，即可在此并发搜索全网小说。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        NavigationLink {
                            BookSourcesView()
                        } label: {
                            Text("前往导入书源")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .padding(.vertical, 8)
                } else if isSearching && aggregatedResults.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在按相似度与测速优先检索 \(min(enabledLegadoSources.count, 20)) 个书源…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let verifiedCount = enabledLegadoSources.filter { $0.lastCheckLatencyMs != nil }.count
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                                .frame(width: 44, height: 44)
                            Image(systemName: "magnifyingglass.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.orange)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("全网书源聚合搜索")
                                .font(.subheadline.weight(.semibold))
                            Text("已启用 \(enabledLegadoSources.count) 个书源（\(verifiedCount) 个已测速），支持书名、作者与自动去重。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        NavigationLink {
                            BookSourcesView()
                        } label: {
                            Text("管理")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.orange.opacity(0.12), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                } else if aggregatedResults.isEmpty {
                    Text("未在已启用的 \(enabledLegadoSources.count) 个书源中搜索到“\(query)”。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    ForEach(aggregatedResults) { agg in
                        Button {
                            selectedAggregatedItem = agg
                        } label: {
                            aggregatedResultRow(agg)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if agg.id == aggregatedResults.last?.id, !isLoadingMoreSearch, !isSearching {
                                Task { await loadNextSearchPage() }
                            }
                        }
                    }

                    if isLoadingMoreSearch {
                        HStack {
                            Spacer()
                            ProgressView()
                            Text("正在自动加载第 \(searchPage + 1) 页…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                }
            } header: {
                if !aggregatedResults.isEmpty {
                    HStack {
                        Text("智能聚合结果 (\(aggregatedResults.count))")
                        Spacer()
                        if isSearching {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 8, for: .scrollContent)
    }

    private var exploreTabContent: some View {
        let exploreSources = sources.filter { $0.isEnabled && !$0.exploreCategories.isEmpty }
        return List {
            if let title = selectedExploreTitle {
                Section {
                    if isExploring {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载「\(title)」…").font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else if exploreResults.isEmpty {
                        Text("该分类暂无解析结果").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        ForEach(exploreResults) { item in
                            Button {
                                selectedAggregatedItem = AggregatedSearchResult(primary: item, alternatives: [], relevanceScore: 0)
                            } label: {
                                legadoResultRow(item)
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if item.id == exploreResults.last?.id, !isLoadingMoreExplore, !isExploring {
                                    Task { await loadNextExplorePage() }
                                }
                            }
                        }

                        if isLoadingMoreExplore {
                            HStack {
                                Spacer()
                                ProgressView()
                                Text("正在自动加载第 \(explorePage + 1) 页…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                    }
                } header: {
                    HStack {
                        Text("发现 · \(title)")
                        Spacer()
                        Button("清除") {
                            selectedExploreTitle = nil
                            exploreResults = []
                        }
                        .font(.caption)
                    }
                }
            }

            if exploreSources.isEmpty {
                ContentUnavailableView(
                    "暂无书源发现分类",
                    systemImage: "sparkles.rectangle.stack",
                    description: Text("请先在右上角「书源管理」导入带发现规则（exploreUrl）的 Legado 书源。")
                )
            } else {
                ForEach(exploreSources) { src in
                    Section(src.name) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                            ForEach(src.exploreCategories) { cat in
                                Button {
                                    Task { await loadExplore(source: src, category: cat) }
                                } label: {
                                    Text(cat.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 8, for: .scrollContent)
    }

    private func aggregatedResultRow(_ agg: AggregatedSearchResult) -> some View {
        let item = agg.primary
        return HStack(spacing: 14) {
            if let cover = item.coverUrl, let url = URL(string: cover) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    default:
                        BookCoverView(title: item.title, author: item.author, coverURL: nil, cornerRadius: 6)
                    }
                }
                .frame(width: 48, height: 68)
            } else {
                BookCoverView(title: item.title, author: item.author, coverURL: nil, cornerRadius: 6)
                    .frame(width: 48, height: 68)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if agg.sourceCount > 1 {
                        Text("\(agg.sourceCount) 源")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text(item.author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(item.sourceName)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    if !item.lastChapter.isEmpty {
                        Text(item.lastChapter)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private func legadoResultRow(_ item: LegadoSearchResult) -> some View {
        HStack(spacing: 14) {
            if let cover = item.coverUrl, let url = URL(string: cover) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        img.resizable().scaledToFill()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    default:
                        BookCoverView(title: item.title, author: item.author, coverURL: nil, cornerRadius: 6)
                    }
                }
                .frame(width: 48, height: 68)
            } else {
                BookCoverView(title: item.title, author: item.author, coverURL: nil, cornerRadius: 6)
                    .frame(width: 48, height: 68)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(item.author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !item.intro.isEmpty {
                    Text(item.intro)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(item.sourceName)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    if !item.lastChapter.isEmpty {
                        Text(item.lastChapter)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private var matchingLocalBooks: [Book] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return localBooks.filter {
            SearchRankingEngine.matchesFuzzy(q, in: [$0.title, $0.author])
        }
    }

    private func startFullSearch() {
        recordSearchHistory(query)
        activeSearchTask?.cancel()
        activeSearchTask = Task {
            await performSearch()
        }
    }

    private func performSearch() async {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            rawSearchResults = []
            aggregatedResults = []
            searchPage = 1
            completedSourceCount = 0
            totalSourceCount = 0
            return
        }

        let activeSources = enabledLegadoSources.map(\.snapshot)
        guard !activeSources.isEmpty else {
            rawSearchResults = []
            aggregatedResults = []
            return
        }

        isSearching = true
        searchPage = 1
        rawSearchResults = []
        aggregatedResults = []
        completedSourceCount = 0
        totalSourceCount = activeSources.count
        searchError = nil
        let latencies = latencyMap
        let maxConcurrency = 8

        await withTaskGroup(of: (UUID, [LegadoSearchResult], Bool).self) { group in
            var nextIndex = 0
            let initialBatch = min(maxConcurrency, activeSources.count)
            for i in 0..<initialBatch {
                let src = activeSources[i]
                group.addTask {
                    await Task.detached(priority: .userInitiated) {
                        do {
                            let res = try await LegadoSourceEngine.search(source: src, key: trimmedQuery, page: 1)
                            return (src.id, res, false)
                        } catch {
                            return (src.id, [], true)
                        }
                    }.value
                }
                nextIndex = i + 1
            }

            var lastUIUpdate = CFAbsoluteTimeGetCurrent()
            var hasPendingSort = false
            var localCompleted = 0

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
                if !batch.isEmpty {
                    rawSearchResults.append(contentsOf: batch)
                    hasPendingSort = true
                }

                let now = CFAbsoluteTimeGetCurrent()
                if hasPendingSort && (now - lastUIUpdate >= 0.28 || localCompleted == activeSources.count) {
                    lastUIUpdate = now
                    hasPendingSort = false
                    completedSourceCount = localCompleted
                    let snapshot = rawSearchResults
                    let ranked = await Task.detached(priority: .userInitiated) {
                        SearchRankingEngine.aggregateAndRank(
                            results: snapshot,
                            query: trimmedQuery,
                            latencyBySourceId: latencies
                        )
                    }.value
                    if !Task.isCancelled {
                        aggregatedResults = ranked
                    }
                } else if localCompleted % 4 == 0 || localCompleted == activeSources.count {
                    completedSourceCount = localCompleted
                }

                if nextIndex < activeSources.count {
                    let src = activeSources[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Task.detached(priority: .userInitiated) {
                            do {
                                let res = try await LegadoSourceEngine.search(source: src, key: trimmedQuery, page: 1)
                                return (src.id, res, false)
                            } catch {
                                return (src.id, [], true)
                            }
                        }.value
                    }
                }
            }

            if hasPendingSort, !Task.isCancelled {
                let snapshot = rawSearchResults
                let ranked = await Task.detached(priority: .userInitiated) {
                    SearchRankingEngine.aggregateAndRank(
                        results: snapshot,
                        query: trimmedQuery,
                        latencyBySourceId: latencies
                    )
                }.value
                if !Task.isCancelled {
                    aggregatedResults = ranked
                }
            }
            completedSourceCount = localCompleted
        }
        isSearching = false
    }

    private func loadNextSearchPage() async {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return }
        let activeSources = Array(enabledLegadoSources.prefix(40).map(\.snapshot))
        guard !activeSources.isEmpty else { return }

        isLoadingMoreSearch = true
        let nextPage = searchPage + 1
        let latencies = latencyMap

        await withTaskGroup(of: [LegadoSearchResult].self) { group in
            for src in activeSources {
                group.addTask {
                    (try? await LegadoSourceEngine.search(source: src, key: trimmedQuery, page: nextPage)) ?? []
                }
            }
            for await batch in group {
                guard !batch.isEmpty else { continue }
                rawSearchResults.append(contentsOf: batch)
            }
        }
        searchPage = nextPage
        aggregatedResults = SearchRankingEngine.aggregateAndRank(
            results: rawSearchResults,
            query: trimmedQuery,
            latencyBySourceId: latencies
        )
        isLoadingMoreSearch = false
    }

    private func loadExplore(source: BookSource, category: LegadoExploreCategory) async {
        isExploring = true
        explorePage = 1
        selectedExploreSource = source
        selectedExploreCategory = category
        selectedExploreTitle = "\(source.name) · \(category.title)"
        exploreResults = (try? await LegadoSourceEngine.explore(source: source.snapshot, exploreUrl: category.url, page: 1)) ?? []
        isExploring = false
    }

    private func loadNextExplorePage() async {
        guard let src = selectedExploreSource, let cat = selectedExploreCategory else { return }
        isLoadingMoreExplore = true
        let nextPage = explorePage + 1
        let more = (try? await LegadoSourceEngine.explore(source: src.snapshot, exploreUrl: cat.url, page: nextPage)) ?? []
        if !more.isEmpty {
            exploreResults.append(contentsOf: more)
            explorePage = nextPage
        }
        isLoadingMoreExplore = false
    }

    private func runDailySourceHealthCheckIfNeeded() async {
        guard BookSourceHealthService.shouldRunDailyCheck() else { return }
        let candidates = sources
            .filter { $0.isEnabled && !$0.ruleSearchJSON.isEmpty && !$0.ruleTocJSON.isEmpty && !$0.ruleContentJSON.isEmpty }
            .sorted { ($0.lastCheckTime ?? .distantPast) < ($1.lastCheckTime ?? .distantPast) }
        guard !candidates.isEmpty else { return }

        BookSourceHealthService.markDailyCheckCompleted()
        let batch = Array(candidates.prefix(25))
        let snapshots = batch.map { ($0.id, $0.snapshot) }

        await withTaskGroup(of: (UUID, Int, Int, String?).self) { group in
            var nextIdx = 0
            for i in 0..<min(4, snapshots.count) {
                let (id, snap) = snapshots[i]
                group.addTask {
                    await Task.detached(priority: .utility) {
                        let res = await LegadoSourceEngine.testSource(snap, keyword: "斗罗")
                        return (id, res.latencyMs, res.count, res.error)
                    }.value
                }
                nextIdx = i + 1
            }

            for await (id, ms, count, err) in group {
                if Task.isCancelled { break }
                if let src = batch.first(where: { $0.id == id }) {
                    src.lastCheckTime = .now
                    if err == nil && count > 0 {
                        src.lastCheckLatencyMs = ms
                        BookSourceHealthService.recordSuccess(sourceId: id)
                    } else {
                        src.lastCheckLatencyMs = nil
                        if BookSourceHealthService.recordFailure(sourceId: id) {
                            src.isEnabled = false
                        }
                    }
                }
                if nextIdx < snapshots.count {
                    let (id, snap) = snapshots[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        await Task.detached(priority: .utility) {
                            let res = await LegadoSourceEngine.testSource(snap, keyword: "斗罗")
                            return (id, res.latencyMs, res.count, res.error)
                        }.value
                    }
                }
            }
        }
    }
}
