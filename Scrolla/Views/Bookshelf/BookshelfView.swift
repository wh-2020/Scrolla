import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct BookshelfView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Book.addedAt, order: .reverse) private var allBooks: [Book]
    @Query(sort: \BookGroup.sortOrder) private var customGroups: [BookGroup]
    @Query(sort: \BookSource.createdAt) private var sources: [BookSource]
    @Query private var replaceRules: [ReplaceRule]

    @State private var searchText = ""
    @State private var selectedGroup = "全部"
    @State private var sortOption: BookshelfSortOption = .lastRead
    @State private var viewStyle: BookshelfViewStyle = .grid

    @State private var isImporting = false
    @State private var isParsingImport = false
    @State private var importError: String?
    @State private var isShowingNewGroupAlert = false
    @State private var newGroupName = ""

    @State private var activeBook: Book?

    // Online search & update check on bookshelf
    @State private var onlineSearchResults: [AggregatedSearchResult] = []
    @State private var isSearchingOnline = false
    @State private var onlineCompletedCount = 0
    @State private var onlineTotalCount = 0
    @State private var onlineSearchTask: Task<Void, Never>?
    @State private var selectedOnlineAgg: AggregatedSearchResult?
    @State private var addingBookIds: Set<String> = []
    @State private var isCheckingUpdates = false
    @State private var toastMessage: String?

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private var groupNames: [String] {
        ["全部"] + customGroups.map(\.name)
    }

    private var continueReadingBook: Book? {
        allBooks.max { lhs, rhs in
            let lDate = lhs.lastReadAt ?? lhs.addedAt
            let rDate = rhs.lastReadAt ?? rhs.addedAt
            return lDate < rDate
        }
    }

    private var filteredBooks: [Book] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = allBooks.filter { book in
            // When searching, search across all groups; otherwise respect selectedGroup
            let matchesGroup = !query.isEmpty || selectedGroup == "全部" || book.groupName == selectedGroup
            let matchesSearch = query.isEmpty || SearchRankingEngine.matchesFuzzy(
                query,
                in: [book.title, book.author, book.groupName, book.bookDescription]
            )
            return matchesGroup && matchesSearch
        }

        if !query.isEmpty {
            return filtered.sorted { lhs, rhs in
                let lScore = SearchRankingEngine.score(query: query, title: lhs.title, author: lhs.author, intro: lhs.bookDescription)
                let rScore = SearchRankingEngine.score(query: query, title: rhs.title, author: rhs.author, intro: rhs.bookDescription)
                if lScore != rScore { return lScore > rScore }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }

        return filtered.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            switch sortOption {
            case .lastRead:
                let lDate = lhs.lastReadAt ?? lhs.addedAt
                let rDate = rhs.lastReadAt ?? rhs.addedAt
                return lDate > rDate
            case .addedAt:
                return lhs.addedAt > rhs.addedAt
            case .title:
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let featured = continueReadingBook, searchText.isEmpty, selectedGroup == "全部" {
                        continueReadingSection(book: featured)
                    }

                    if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        allBooksHeader
                        groupFilterBar
                    } else if !filteredBooks.isEmpty {
                        Text("书架内匹配 (\(filteredBooks.count))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                    }

                    if filteredBooks.isEmpty {
                        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            emptyStateView
                        }
                    } else if viewStyle == .grid {
                        gridContent
                    } else {
                        listContent
                    }

                    if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        onlineSearchSection
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .ttsMiniPlayerBottomInset()
            .navigationTitle("书架")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索书架或全网书名、作者")
            .onSubmit(of: .search) {
                startOnlineSearchFromBookshelf()
            }
            .onChange(of: searchText) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    onlineSearchTask?.cancel()
                    onlineSearchResults = []
                    isSearchingOnline = false
                }
            }
            .refreshable {
                await checkOnlineUpdates()
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isImporting = true
                    } label: {
                        Image(systemName: "plus")
                    }

                    Menu {
                        Button {
                            Task { await checkOnlineUpdates() }
                        } label: {
                            Label("检查在线书籍更新", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isCheckingUpdates)

                        Button {
                            isShowingNewGroupAlert = true
                        } label: {
                            Label("新建分组", systemImage: "folder.badge.plus")
                        }

                        Divider()

                        Picker("排序方式", selection: $sortOption) {
                            ForEach(BookshelfSortOption.allCases, id: \.self) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                    } label: {
                        if isCheckingUpdates {
                            ProgressView()
                        } else {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [
                    UTType(filenameExtension: "epub") ?? .data,
                    .plainText
                ],
                allowsMultipleSelection: true
            ) { result in
                handleFileImport(result)
            }
            .alert("导入失败", isPresented: .init(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .alert("新建分组", isPresented: $isShowingNewGroupAlert) {
                TextField("分组名称", text: $newGroupName)
                Button("取消", role: .cancel) { newGroupName = "" }
                Button("创建") {
                    let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, !groupNames.contains(trimmed) {
                        modelContext.insert(BookGroup(name: trimmed, sortOrder: customGroups.count))
                        selectedGroup = trimmed
                    }
                    newGroupName = ""
                }
            }
            .fullScreenCover(item: $activeBook) { book in
                ReaderContainerView(book: book)
            }
            .sheet(item: $selectedOnlineAgg) { agg in
                OnlineBookDetailSheet(
                    result: agg.primary,
                    source: sources.first(where: { $0.id == agg.primary.sourceId }),
                    alternativeResults: agg.alternatives,
                    allSources: sources
                )
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassCard(cornerRadius: 20, material: .ultraThinMaterial)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay {
                if isParsingImport {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("正在解析导入图书…")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .glassCard(cornerRadius: 20, material: .ultraThinMaterial)
                }
            }
        }
    }

    private func continueReadingSection(book: Book) -> some View {
        let isPlayingThisBook = TTSPlaybackManager.shared.isActive
            && TTSPlaybackManager.shared.currentBookId == book.id
            && TTSPlaybackManager.shared.isPlaying

        return HStack(spacing: 12) {
            Button {
                openBook(book)
            } label: {
                HStack(spacing: 12) {
                    BookCoverView(
                        title: book.title,
                        author: book.author,
                        coverURL: book.coverURL,
                        remoteCoverURL: book.coverUrlString.flatMap(URL.init(string:)),
                        cornerRadius: 8
                    )
                    .frame(width: 50, height: 70)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("继续阅读")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text("·")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text("第 \(book.currentChapterIndex + 1)/\(max(1, book.totalChapters)) 章")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text(book.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            ProgressView(value: book.readingProgress)
                                .tint(.accentColor)
                            Text("\(Int(book.readingProgress * 100))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                playBookDirectly(book)
            } label: {
                Image(systemName: isPlayingThisBook ? "pause.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        }
        .padding(.horizontal)
    }

    private func playBookDirectly(_ book: Book) {
        let tts = TTSPlaybackManager.shared
        if tts.isActive && tts.currentBookId == book.id {
            tts.togglePlayPause()
            return
        }

        let targetChapter = (book.lastTTSChapterIndex > 0 || book.lastTTSParagraphIndex > 0)
            ? book.lastTTSChapterIndex
            : book.currentChapterIndex
        let targetPara = (book.lastTTSChapterIndex > 0 || book.lastTTSParagraphIndex > 0)
            ? book.lastTTSParagraphIndex
            : book.currentParagraphIndex
        let resumeTime = book.lastTTSAudioTime

        let dir = book.bookDirectoryURL
        let coverURL = book.coverURL
        let format = book.fileFormat.lowercased()
        let title = book.title
        let author = book.author
        let desc = book.bookDescription
        let coverRel = book.coverRelativePath
        let sourceId = book.sourceId
        let sourceSnapshot = sources.first(where: { $0.id == sourceId })?.snapshot

        Task {
            do {
                var parsed: ParsedEPUB = try await Task.detached(priority: .userInitiated) {
                    if format == "online" {
                        let tocItems = try OnlineBookCacheService.loadTOC(from: dir)
                        return OnlineBookCacheService.buildParsedOnlineBook(
                            bookDir: dir,
                            title: title,
                            author: author,
                            description: desc,
                            coverRelativePath: coverRel,
                            tocItems: tocItems
                        )
                    } else if format == "txt" {
                        return try TXTParserService.loadParsedTXT(from: dir, title: title)
                    } else {
                        return try EPUBParserService.loadParsedEPUB(from: dir)
                    }
                }.value

                let clampedCh = max(0, min(targetChapter, max(0, parsed.chapters.count - 1)))
                if format == "online", parsed.chapters.indices.contains(clampedCh) {
                    var loadedParas = await Task.detached(priority: .userInitiated) {
                        OnlineBookCacheService.loadChapterParagraphs(chapterIndex: clampedCh, from: dir)
                    }.value
                    if loadedParas == nil, let snap = sourceSnapshot {
                        let href = parsed.chapters[clampedCh].href
                        loadedParas = try? await Task.detached(priority: .userInitiated) {
                            let paras = try await LegadoSourceEngine.fetchChapterContent(source: snap, chapterUrl: href)
                            try? OnlineBookCacheService.saveChapterParagraphs(paras, chapterIndex: clampedCh, to: dir)
                            return paras
                        }.value
                    }
                    if let loadedParas {
                        var chs = parsed.chapters
                        chs[clampedCh].paragraphs = loadedParas
                        parsed = ParsedEPUB(
                            rootDirectory: parsed.rootDirectory,
                            opfDirectory: parsed.opfDirectory,
                            metadata: parsed.metadata,
                            chapters: chs,
                            toc: parsed.toc
                        )
                    }
                }

                let ruleSnapshots = replaceRules.map {
                    ContentFilterService.ReplaceRuleSnapshot(pattern: $0.pattern, replacement: $0.replacement, isRegex: $0.isRegex, scope: $0.scope, isEnabled: $0.isEnabled)
                }
                let filteredChapters = parsed.chapters.map { ch -> EPUBChapter in
                    guard !ch.paragraphs.isEmpty else { return ch }
                    var copy = ch
                    copy.paragraphs = ContentFilterService.applyRuleSnapshots(ruleSnapshots, bookTitle: title, to: ch.paragraphs)
                    return copy
                }

                let coverImg = coverURL.flatMap { try? Data(contentsOf: $0) }.flatMap { UIImage(data: $0) }
                await MainActor.run {
                    tts.activeReplaceRules = ruleSnapshots
                    tts.onProgressPersisted = { chIdx, paraIdx, audioTime in
                        book.lastTTSChapterIndex = chIdx
                        book.lastTTSParagraphIndex = paraIdx
                        book.lastTTSAudioTime = audioTime
                        try? modelContext.save()
                    }
                    let chaptersSnapshot = filteredChapters
                    tts.onNeedLoadOnlineChapter = { chIdx in
                        guard chaptersSnapshot.indices.contains(chIdx) else { return nil }
                        if let disk = await Task.detached(priority: .userInitiated, operation: {
                            OnlineBookCacheService.loadChapterParagraphs(chapterIndex: chIdx, from: dir)
                        }).value {
                            return ContentFilterService.applyRuleSnapshots(ruleSnapshots, bookTitle: title, to: disk)
                        }
                        guard let snap = sourceSnapshot else { return nil }
                        let href = chaptersSnapshot[chIdx].href
                        guard let rawParas = try? await Task.detached(priority: .userInitiated, operation: {
                            let paras = try await LegadoSourceEngine.fetchChapterContent(source: snap, chapterUrl: href)
                            try? OnlineBookCacheService.saveChapterParagraphs(paras, chapterIndex: chIdx, to: dir)
                            return paras
                        }).value else {
                            return nil
                        }
                        return ContentFilterService.applyRuleSnapshots(ruleSnapshots, bookTitle: title, to: rawParas)
                    }
                    tts.startReading(
                        book: book,
                        chapters: filteredChapters,
                        chapterIndex: clampedCh,
                        paragraphIndex: targetPara,
                        resumeFromTime: resumeTime,
                        coverImage: coverImg
                    )
                }
            } catch {
                await MainActor.run {
                    showBookshelfToast("无法开始播放：\(error.localizedDescription)")
                }
            }
        }
    }

    private var allBooksHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("全部书籍")
                    .font(.headline)
                Text("\(filteredBooks.count) 本")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 12) {
                Button {
                    withAnimation(.snappy) { viewStyle = .grid }
                } label: {
                    Image(systemName: "square.grid.2x2.fill")
                        .foregroundStyle(viewStyle == .grid ? .primary : .tertiary)
                }

                Button {
                    withAnimation(.snappy) { viewStyle = .list }
                } label: {
                    Image(systemName: "list.bullet")
                        .foregroundStyle(viewStyle == .list ? .primary : .tertiary)
                }
            }
            .font(.subheadline)
        }
        .padding(.horizontal)
    }

    private var groupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(groupNames, id: \.self) { name in
                    Button {
                        withAnimation(.snappy) {
                            selectedGroup = name
                        }
                    } label: {
                        Text(name)
                            .font(.caption.weight(selectedGroup == name ? .semibold : .regular))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(selectedGroup == name ? Color.primary : Color(.secondarySystemGroupedBackground))
                            )
                            .foregroundStyle(selectedGroup == name ? Color(.systemBackground) : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    private var gridContent: some View {
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(filteredBooks) { book in
                Button {
                    openBook(book)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            BookCoverView(
                                title: book.title,
                                author: book.author,
                                coverURL: book.coverURL,
                                remoteCoverURL: book.coverUrlString.flatMap(URL.init(string:)),
                                cornerRadius: 8
                            )
                                .aspectRatio(0.7, contentMode: .fit)

                            if book.hasUpdate {
                                Text("更新")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.orange, in: Capsule())
                                    .padding(5)
                            } else if book.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 9))
                                    .padding(4)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .padding(5)
                            } else if book.lastReadAt == nil {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 7, height: 7)
                                    .padding(5)
                            }
                        }

                        Text(book.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .foregroundStyle(.primary)

                        Text(book.author)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        ProgressView(value: book.readingProgress)
                            .tint(.primary)
                            .scaleEffect(y: 0.7)

                        Text(book.readingProgress > 0 ? "已读 \(Int(book.readingProgress * 100))%" : "未读")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    bookContextMenu(for: book)
                }
            }
        }
        .padding(.horizontal)
    }

    private var listContent: some View {
        LazyVStack(spacing: 10) {
            ForEach(filteredBooks) { book in
                Button {
                    openBook(book)
                } label: {
                    HStack(spacing: 14) {
                        BookCoverView(
                            title: book.title,
                            author: book.author,
                            coverURL: book.coverURL,
                            remoteCoverURL: book.coverUrlString.flatMap(URL.init(string:)),
                            cornerRadius: 6
                        )
                            .frame(width: 52, height: 74)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(book.title)
                                    .font(.headline)
                                    .lineLimit(1)
                                if book.hasUpdate {
                                    Text("更新")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.orange, in: Capsule())
                                }
                                if book.isPinned {
                                    Image(systemName: "pin.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Text(book.fileFormat.uppercased())
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }

                            Text(book.author)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            HStack(spacing: 8) {
                                ProgressView(value: book.readingProgress)
                                    .tint(.primary)
                                Text("\(Int(book.readingProgress * 100))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    bookContextMenu(for: book)
                }
            }
        }
        .padding(.horizontal)
    }

    private var emptyStateView: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 14) {
            Image(systemName: isSearching ? "magnifyingglass" : "books.vertical")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(isSearching ? "未找到匹配的书籍" : "书架暂无书籍")
                .font(.headline)
            Text(isSearching
                 ? "书架中没有与“\(searchText)”匹配的书名、作者或分组。"
                 : "支持从「文件」App 导入 EPUB / TXT 电子书，或在微信/Safari 中直接用 Scrolla 打开。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button {
                if isSearching {
                    searchText = ""
                } else {
                    isImporting = true
                }
            } label: {
                Text(isSearching ? "清除搜索" : "导入 EPUB / TXT")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.primary, in: Capsule())
                    .foregroundStyle(Color(.systemBackground))
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    @ViewBuilder
    private func bookContextMenu(for book: Book) -> some View {
        Button {
            openBook(book)
        } label: {
            Label("继续阅读", systemImage: "book.pages")
        }

        Button {
            book.isPinned.toggle()
        } label: {
            Label(book.isPinned ? "取消置顶" : "置顶书籍", systemImage: book.isPinned ? "pin.slash" : "pin")
        }

        Menu("移动到分组") {
            ForEach(groupNames, id: \.self) { group in
                Button {
                    book.groupName = group
                } label: {
                    HStack {
                        Text(group)
                        if book.groupName == group {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }

        Divider()

        Button(role: .destructive) {
            deleteBook(book)
        } label: {
            Label("删除书籍", systemImage: "trash")
        }
    }

    private func openBook(_ book: Book) {
        onlineSearchTask?.cancel()
        isSearchingOnline = false
        book.lastReadAt = .now
        book.hasUpdate = false
        activeBook = book
    }

    // MARK: - Bookshelf Online Search & Update Check

    private var onlineSearchSection: some View {
        let enabledSources = sources.filter {
            $0.isEnabled
                && !$0.ruleSearchJSON.isEmpty
                && !$0.ruleTocJSON.isEmpty
                && !$0.ruleContentJSON.isEmpty
                && !($0.lastCheckTime != nil && $0.lastCheckLatencyMs == nil)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("全网书源搜索")
                    .font(.headline)
                Spacer()
                if !enabledSources.isEmpty {
                    Button {
                        startOnlineSearchFromBookshelf()
                    } label: {
                        Text(isSearchingOnline ? "重新搜索" : "搜「\(searchText)」")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
            .padding(.horizontal)

            if isSearchingOnline && onlineTotalCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("已检索 \(onlineCompletedCount)/\(onlineTotalCount) 个书源 · 聚合 \(onlineSearchResults.count) 本")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("停止") {
                            onlineSearchTask?.cancel()
                            isSearchingOnline = false
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    }
                    ProgressView(value: Double(onlineCompletedCount), total: Double(max(1, onlineTotalCount)))
                        .tint(.orange)
                }
                .padding(.horizontal)
            }

            if enabledSources.isEmpty {
                Text("暂无已启用书源，请前往「发现 → 书源管理」导入书源。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            } else if onlineSearchResults.isEmpty && !isSearchingOnline {
                Button {
                    startOnlineSearchFromBookshelf()
                } label: {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        Text("点击在 \(enabledSources.count) 个书源中搜索“\(searchText)”")
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(onlineSearchResults.prefix(30)) { agg in
                        let item = agg.primary
                        let alreadyInShelf = OnlineBookCacheService.findExistingBook(title: item.title, author: item.author, in: allBooks) != nil
                        HStack(spacing: 12) {
                            BookCoverView(
                                title: item.title,
                                author: item.author,
                                coverURL: nil,
                                remoteCoverURL: item.coverUrl.flatMap(URL.init(string:)),
                                cornerRadius: 6
                            )
                            .frame(width: 48, height: 68)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    if agg.sourceCount > 1 {
                                        Text("\(agg.sourceCount) 源")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.orange.opacity(0.16), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(item.author)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(item.sourceName)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            Button {
                                Task { await quickAddToShelf(item) }
                            } label: {
                                if addingBookIds.contains(item.id) {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text(alreadyInShelf ? "已在书架" : "加书架")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(alreadyInShelf ? Color.secondary.opacity(0.15) : Color.orange, in: Capsule())
                                        .foregroundStyle(alreadyInShelf ? Color.secondary : Color.white)
                                }
                            }
                            .disabled(alreadyInShelf || addingBookIds.contains(item.id))
                        }
                        .padding(10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .onTapGesture {
                            selectedOnlineAgg = agg
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
        .padding(.top, 8)
    }

    private func startOnlineSearchFromBookshelf() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        onlineSearchTask?.cancel()
        onlineSearchTask = Task {
            let activeSources = sources
                .filter {
                    $0.isEnabled
                        && !$0.ruleSearchJSON.isEmpty
                        && !$0.ruleTocJSON.isEmpty
                        && !$0.ruleContentJSON.isEmpty
                        && !($0.lastCheckTime != nil && $0.lastCheckLatencyMs == nil)
                }
                .sorted { ($0.lastCheckLatencyMs ?? 99999) < ($1.lastCheckLatencyMs ?? 99999) }
                .map(\.snapshot)
            guard !activeSources.isEmpty else { return }

            isSearchingOnline = true
            onlineCompletedCount = 0
            onlineTotalCount = activeSources.count
            onlineSearchResults = []
            var raw: [LegadoSearchResult] = []
            var builtLatencies: [UUID: Int] = [:]
            for s in sources {
                if let ms = s.lastCheckLatencyMs { builtLatencies[s.id] = ms }
            }
            let latencies = builtLatencies

            await withTaskGroup(of: [LegadoSearchResult].self) { group in
                var nextIdx = 0
                for i in 0..<min(8, activeSources.count) {
                    let src = activeSources[i]
                    group.addTask {
                        await Task.detached(priority: .userInitiated) {
                            (try? await LegadoSourceEngine.search(source: src, key: q, page: 1)) ?? []
                        }.value
                    }
                    nextIdx = i + 1
                }

                var localCompleted = 0
                var lastUIUpdate = CFAbsoluteTimeGetCurrent()
                var hasPendingSort = false

                for await batch in group {
                    if Task.isCancelled { break }
                    localCompleted += 1
                    if !batch.isEmpty {
                        raw.append(contentsOf: batch)
                        hasPendingSort = true
                    }

                    let now = CFAbsoluteTimeGetCurrent()
                    if hasPendingSort && (now - lastUIUpdate >= 0.28 || localCompleted == activeSources.count) {
                        lastUIUpdate = now
                        hasPendingSort = false
                        onlineCompletedCount = localCompleted
                        let snapshot = raw
                        let ranked = await Task.detached(priority: .userInitiated) {
                            SearchRankingEngine.aggregateAndRank(results: snapshot, query: q, latencyBySourceId: latencies)
                        }.value
                        if !Task.isCancelled {
                            onlineSearchResults = ranked
                        }
                    } else if localCompleted % 4 == 0 || localCompleted == activeSources.count {
                        onlineCompletedCount = localCompleted
                    }

                    if nextIdx < activeSources.count {
                        let src = activeSources[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            await Task.detached(priority: .userInitiated) {
                                (try? await LegadoSourceEngine.search(source: src, key: q, page: 1)) ?? []
                            }.value
                        }
                    }
                }

                if hasPendingSort, !Task.isCancelled {
                    let snapshot = raw
                    let ranked = await Task.detached(priority: .userInitiated) {
                        SearchRankingEngine.aggregateAndRank(results: snapshot, query: q, latencyBySourceId: latencies)
                    }.value
                    if !Task.isCancelled {
                        onlineSearchResults = ranked
                    }
                }
                onlineCompletedCount = localCompleted
            }
            isSearchingOnline = false
        }
    }

    private func quickAddToShelf(_ result: LegadoSearchResult) async {
        if OnlineBookCacheService.findExistingBook(title: result.title, author: result.author, in: allBooks) != nil {
            showBookshelfToast("《\(result.title)》已在书架中")
            return
        }
        guard let source = sources.first(where: { $0.id == result.sourceId }) else { return }
        addingBookIds.insert(result.id)
        defer { addingBookIds.remove(result.id) }

        let snapshot = source.snapshot
        do {
            let (info, chapters) = try await Task.detached(priority: .userInitiated) {
                let info = try await LegadoSourceEngine.fetchBookInfo(
                    source: snapshot,
                    bookUrl: result.bookUrl,
                    fallbackTitle: result.title,
                    fallbackAuthor: result.author
                )
                let chapters = try await LegadoSourceEngine.fetchTOC(source: snapshot, tocUrl: info.tocUrl)
                return (info, chapters)
            }.value

            if OnlineBookCacheService.findExistingBook(title: info.title, author: info.author, in: allBooks) != nil {
                showBookshelfToast("《\(info.title)》已在书架中")
                return
            }

            let bookId = UUID()
            let (relPath, dirURL) = try OnlineBookCacheService.createBookDirectory(bookId: bookId)
            try OnlineBookCacheService.saveTOC(chapters, to: dirURL)
            let coverUrlStr = info.coverUrl ?? result.coverUrl

            let book = Book(
                id: bookId,
                title: info.title,
                author: info.author,
                bookDescription: info.intro.isEmpty ? result.intro : info.intro,
                folderRelativePath: relPath,
                coverRelativePath: nil,
                fileFormat: "online",
                fileSize: 0,
                totalChapters: max(1, chapters.count),
                sourceId: source.id,
                bookUrl: result.bookUrl,
                tocUrl: info.tocUrl,
                coverUrlString: coverUrlStr,
                latestChapterTitle: chapters.last?.title
            )
            modelContext.insert(book)
            showBookshelfToast("已将《\(book.title)》加入书架")

            // Download cover asynchronously so slow cover CDN never blocks UI
            let referer = source.url
            Task { @MainActor in
                let rel = await Task.detached(priority: .utility) {
                    await OnlineBookCacheService.downloadCoverIfAvailable(from: coverUrlStr, to: dirURL, referer: referer)
                }.value
                if let rel {
                    book.coverRelativePath = rel
                }
            }
        } catch {
            showBookshelfToast("加入失败：\(error.localizedDescription)")
        }
    }

    private func checkOnlineUpdates() async {
        let onlineBooks = allBooks.filter { $0.fileFormat.lowercased() == "online" && $0.sourceId != nil && $0.tocUrl != nil }
        guard !onlineBooks.isEmpty else {
            showBookshelfToast("当前书架暂无在线书籍")
            return
        }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }

        var updatedCount = 0
        for book in onlineBooks {
            guard let sourceId = book.sourceId,
                  let source = sources.first(where: { $0.id == sourceId }),
                  let tocUrl = book.tocUrl else { continue }
            let dir = book.bookDirectoryURL
            let snap = source.snapshot
            if let res = await Task.detached(priority: .utility, operation: {
                await OnlineBookCacheService.checkOnlineBookUpdate(
                    bookDir: dir,
                    tocUrl: tocUrl,
                    source: snap
                )
            }).value {
                book.lastCheckedUpdateAt = .now
                if res.updated {
                    book.hasUpdate = true
                    book.latestChapterTitle = res.latestTitle
                    book.totalChapters = max(book.totalChapters, res.totalCount)
                    updatedCount += 1
                }
            }
        }
        showBookshelfToast(updatedCount > 0 ? "发现 \(updatedCount) 本书有新章节" : "书架书籍均已最新")
    }

    private func showBookshelfToast(_ msg: String) {
        withAnimation(.snappy) {
            toastMessage = msg
        }
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.snappy) {
                if toastMessage == msg {
                    toastMessage = nil
                }
            }
        }
    }

    private func deleteBook(_ book: Book) {
        try? FileManager.default.removeItem(at: book.bookDirectoryURL)
        modelContext.delete(book)
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error.localizedDescription
        case .success(let urls):
            let targetGroup = selectedGroup == "全部" ? "全部" : selectedGroup
            isParsingImport = true
            Task {
                defer { isParsingImport = false }
                for url in urls {
                    do {
                        let ext = url.pathExtension.lowercased()
                        let imported: EPUBImportResult = try await Task.detached(priority: .userInitiated) {
                            if ext == "txt" {
                                return try TXTParserService.importTXT(from: url)
                            } else {
                                return try EPUBParserService.importEPUB(from: url)
                            }
                        }.value
                        let book = Book(
                            id: imported.bookId,
                            title: imported.parsed.metadata.title,
                            author: imported.parsed.metadata.author,
                            bookDescription: imported.parsed.metadata.description,
                            folderRelativePath: imported.folderRelativePath,
                            coverRelativePath: imported.parsed.metadata.coverRelativePath,
                            fileFormat: ext == "txt" ? "txt" : "epub",
                            fileSize: imported.fileSize,
                            totalChapters: imported.parsed.chapters.count,
                            groupName: targetGroup
                        )
                        modelContext.insert(book)
                    } catch {
                        importError = "《\(url.lastPathComponent)》导入失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }
}
