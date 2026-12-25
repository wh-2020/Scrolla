import SwiftData
import SwiftUI

struct ReaderContainerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @Query private var allBookmarks: [Bookmark]
    @Query private var allHighlights: [ReadingHighlight]
    @Query(sort: \ReplaceRule.createdAt, order: .reverse) private var replaceRules: [ReplaceRule]

    let book: Book

    @State private var settings = ReaderSettings.shared
    @State private var ttsManager = TTSPlaybackManager.shared

    @State private var parsedEPUB: ParsedEPUB?
    @State private var displayedChapters: [EPUBChapter] = []
    @State private var loadError: String?
    @State private var currentChapterIndex: Int = 0
    @State private var showHUD = false
    @State private var showTOC = false
    @State private var showLeftTOCDrawer = false
    @State private var showSettings = false
    @State private var showReplaceRules = false
    @State private var showChangeSource = false
    @State private var chapterSliderValue: Double = 0
    @State private var visibleParagraphIndex: Int = 0
    @State private var locateTTSTrigger: UUID?
    @State private var cachedCoverImage: UIImage?
    @State private var sessionStartTime: Date = .now
    @State private var isFetchingOnlineChapter = false
    @State private var onlineChapterError: String?
    @State private var isAIFiltering = false
    @State private var lastObservedTTSChapter: Int?
    @State private var readerToastMessage: String?
    @State private var prefetchChaptersTask: Task<Void, Never>?
    @State private var cacheAllChaptersTask: Task<Void, Never>?
    @State private var isCachingAllChapters = false
    @State private var cacheAllProgress: (done: Int, total: Int) = (0, 0)

    init(book: Book) {
        self.book = book
        let bookId = book.id
        _allBookmarks = Query(filter: #Predicate<Bookmark> { $0.bookId == bookId }, sort: \Bookmark.createdAt, order: .reverse)
        _allHighlights = Query(filter: #Predicate<ReadingHighlight> { $0.bookId == bookId }, sort: \ReadingHighlight.createdAt, order: .reverse)
    }

    private var palette: ThemePalette {
        settings.theme.resolvedPalette(colorScheme: colorScheme)
    }

    private var chapters: [EPUBChapter] {
        displayedChapters
    }

    private var currentChapter: EPUBChapter? {
        chapters.indices.contains(currentChapterIndex) ? chapters[currentChapterIndex] : nil
    }

    private var highlightedParagraph: Int? {
        guard ttsManager.isActive,
              ttsManager.currentBookId == book.id,
              ttsManager.currentChapterIndex == currentChapterIndex else {
            return nil
        }
        return ttsManager.currentParagraphIndex
    }

    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()

            if let parsed = parsedEPUB, let chapter = currentChapter {
                VStack(spacing: 0) {
                    Group {
                        if book.readingMode == .reflow || book.fileFormat.lowercased() != "epub" {
                            ReflowReaderView(
                                chapters: chapters,
                                currentChapterIndex: currentChapterIndex,
                                initialParagraphIndex: book.currentParagraphIndex,
                                settings: settings,
                                palette: palette,
                                highlightedParagraphIndex: highlightedParagraph,
                                locateTrigger: locateTTSTrigger,
                                onTapCenter: {
                                    withAnimation(.snappy) {
                                        showHUD.toggle()
                                    }
                                },
                                onChapterChanged: { newIdx in
                                    guard chapters.indices.contains(newIdx), newIdx != currentChapterIndex else { return }
                                    currentChapterIndex = newIdx
                                    chapterSliderValue = Double(newIdx)
                                    visibleParagraphIndex = 0
                                    book.currentChapterIndex = newIdx
                                    book.currentParagraphIndex = 0
                                    book.lastReadAt = .now
                                    book.readingProgress = chapters.count > 1 ? Double(newIdx) / Double(chapters.count - 1) : 1.0
                                    try? modelContext.save()
                                    Task { await ensureOnlineChapterLoaded(at: newIdx) }
                                },
                                onVisibleParagraphChanged: { paraIdx in
                                    guard visibleParagraphIndex != paraIdx else { return }
                                    visibleParagraphIndex = paraIdx
                                    if book.currentParagraphIndex != paraIdx {
                                        book.currentParagraphIndex = paraIdx
                                        book.lastReadAt = .now
                                        try? modelContext.save()
                                    }
                                },
                                onParagraphTapped: { paraIdx in
                                    startTTS(fromParagraph: paraIdx)
                                },
                                onHighlightText: { paraIdx, text in
                                    let item = ReadingHighlight(
                                        bookId: book.id,
                                        chapterIndex: currentChapterIndex,
                                        paragraphIndex: paraIdx,
                                        selectedText: text
                                    )
                                    modelContext.insert(item)
                                    showToast("已添加划线笔记")
                                },
                                onBlockAdText: { text in
                                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !trimmed.isEmpty else { return }
                                    modelContext.insert(
                                        ReplaceRule(
                                            name: "屏蔽：\(String(trimmed.prefix(12)))",
                                            pattern: trimmed,
                                            replacement: "",
                                            isRegex: false,
                                            isEnabled: true,
                                            scope: book.title
                                        )
                                    )
                                    showToast("已屏蔽该广告文本")
                                }
                            )
                        } else {
                            OriginalWebReaderView(
                                chapterURL: chapter.fileURL,
                                readAccessURL: parsed.rootDirectory,
                                palette: palette,
                                onTapCenter: {
                                    withAnimation(.snappy) {
                                        showHUD.toggle()
                                    }
                                }
                            )
                        }
                    }

                    if !showHUD && !(ttsManager.isActive && ttsManager.currentBookId == book.id) {
                        readerStatusBar
                            .background(palette.background)
                    } else if ttsManager.isActive && ttsManager.currentBookId == book.id && !showHUD {
                        Color.clear
                            .frame(height: 76)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
            } else if let parsed = parsedEPUB, parsed.chapters.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 40))
                        .foregroundStyle(.orange)
                    Text("未解析到章节目录")
                        .font(.headline)
                    Text("当前书源可能已失效或格式不兼容，建议切换其他书源。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    HStack(spacing: 12) {
                        Button("返回") { dismiss() }
                            .buttonStyle(.bordered)
                        if book.fileFormat.lowercased() == "online" {
                            Button("一键换源") { showChangeSource = true }
                                .buttonStyle(.borderedProminent)
                                .tint(.orange)
                        }
                    }
                }
            } else if let loadError {
                ContentUnavailableView("无法打开书籍", systemImage: "exclamationmark.triangle", description: Text(loadError))
                    .overlay(alignment: .topLeading) {
                        Button("返回") { dismiss() }
                            .padding()
                    }
            } else {
                VStack(spacing: 16) {
                    ProgressView("正在解析章节…")
                    Button("返回") { dismiss() }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline)
                            .padding(12)
                    }
                }
            }

            // Glassmorphism HUD overlay
            if showHUD {
                hudOverlay
                    .transition(.opacity)
            }

            // Left-edge swipe zone to open TOC drawer
            if !showLeftTOCDrawer, parsedEPUB != nil {
                HStack {
                    Color.clear
                        .frame(width: 34)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 12)
                                .onEnded { value in
                                    if value.translation.width > 32 {
                                        withAnimation(.snappy) {
                                            showHUD = false
                                            showLeftTOCDrawer = true
                                        }
                                    }
                                }
                        )
                    Spacer()
                }
            }

            // Left slide-out TOC drawer
            if showLeftTOCDrawer {
                TOCLeftDrawerView(
                    bookTitle: book.title,
                    author: book.author,
                    coverURL: book.coverURL,
                    remoteCoverURL: book.coverUrlString.flatMap(URL.init(string:)),
                    chapters: displayedChapters,
                    currentChapterIndex: currentChapterIndex,
                    isOnlineBook: book.fileFormat.lowercased() == "online",
                    onSelectChapter: { idx in
                        goToChapter(idx)
                    },
                    onOpenBookmarksAndHighlights: {
                        withAnimation(.snappy) {
                            showLeftTOCDrawer = false
                        }
                        showTOC = true
                    },
                    onDismiss: {
                        withAnimation(.snappy) {
                            showLeftTOCDrawer = false
                        }
                    }
                )
                .transition(.move(edge: .leading))
                .zIndex(20)
            }

            // Floating TTS bar when active and HUD is hidden (or above HUD)
            if ttsManager.isActive && ttsManager.currentBookId == book.id && !showHUD {
                VStack {
                    Spacer()
                    TTSPlayerOverlay(ttsManager: ttsManager, settings: settings)
                        .padding(.bottom, 16)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isFetchingOnlineChapter || isAIFiltering {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(isAIFiltering ? "正在智能净化本章广告…" : "正在加载在线章节…")
                        .font(.caption)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassCard(cornerRadius: 16, material: .ultraThinMaterial)
            } else if let chapterErr = onlineChapterError,
                      book.fileFormat.lowercased() == "online",
                      (currentChapter?.paragraphs.isEmpty ?? true) {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.icloud")
                        .font(.system(size: 36))
                        .foregroundStyle(.orange)
                    Text("当前书源章节加载失败")
                        .font(.headline)
                    Text(chapterErr)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("重试") {
                            onlineChapterError = nil
                            Task { await ensureOnlineChapterLoaded(at: currentChapterIndex) }
                        }
                        .buttonStyle(.bordered)

                        Button("一键换源") {
                            showChangeSource = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                }
                .padding(22)
                .glassCard(cornerRadius: 20, material: .ultraThinMaterial)
                .padding(.horizontal, 28)
            }

            if isCachingAllChapters {
                VStack {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在缓存全本 \(cacheAllProgress.done)/\(cacheAllProgress.total) 章")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                        Button("取消") {
                            cancelCacheAllChapters()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassCard(cornerRadius: 18, material: .ultraThinMaterial)
                    .padding(.top, showHUD ? 72 : 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let toast = readerToastMessage {
                VStack {
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassCard(cornerRadius: 20, material: .ultraThinMaterial)
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .statusBarHidden(!showHUD)
        .task {
            sessionStartTime = .now
            await loadBook()
        }
        .onChange(of: replaceRules.count) { _, _ in
            refreshDisplayedChapters()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                recordReadingSession()
                try? modelContext.save()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            recordReadingSession()
            try? modelContext.save()
        }
        .onDisappear {
            prefetchChaptersTask?.cancel()
            cacheAllChaptersTask?.cancel()
            recordReadingSession()
            try? modelContext.save()
            WebDAVSyncService.performAutoBackupIfEnabled(context: modelContext)
        }
        .sheet(isPresented: $showTOC) {
            if let parsedEPUB {
                TOCAndBookmarksSheet(
                    book: book,
                    toc: parsedEPUB.toc,
                    currentChapterIndex: currentChapterIndex,
                    bookmarks: allBookmarks,
                    highlights: allHighlights,
                    onSelectChapter: { idx in
                        goToChapter(idx)
                    },
                    onDeleteBookmark: { modelContext.delete($0) },
                    onDeleteHighlight: { modelContext.delete($0) }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(settings: settings)
        }
        .sheet(isPresented: $showReplaceRules) {
            NavigationStack {
                ReplaceRulesView(defaultScope: book.title)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("关闭") { showReplaceRules = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showChangeSource) {
            ChangeSourceSheet(
                book: book,
                currentChapterTitle: currentChapter?.title ?? "",
                currentChapterIndex: currentChapterIndex
            ) { newTOC, matchedIndex in
                let built = OnlineBookCacheService.buildParsedOnlineBook(
                    bookDir: book.bookDirectoryURL,
                    title: book.title,
                    author: book.author,
                    description: book.bookDescription,
                    coverRelativePath: book.coverRelativePath,
                    tocItems: newTOC
                )
                self.parsedEPUB = built
                refreshDisplayedChapters()
                self.currentChapterIndex = matchedIndex
                self.chapterSliderValue = Double(matchedIndex)
                book.currentChapterIndex = matchedIndex
                book.currentParagraphIndex = 0
                self.onlineChapterError = nil
                showToast("已切换书源，正在加载当前章节…")
                Task { await ensureOnlineChapterLoaded(at: matchedIndex) }
            }
        }
        .alert("语音朗读提示", isPresented: .init(
            get: { ttsManager.fallbackPromptMessage != nil },
            set: { if !$0 { ttsManager.fallbackPromptMessage = nil } }
        )) {
            Button("取消", role: .cancel) {
                ttsManager.stop()
            }
            Button("切换离线语音") {
                ttsManager.switchToOfflineFallback()
            }
        } message: {
            Text(ttsManager.fallbackPromptMessage ?? "")
        }
    }

    private var readerStatusBar: some View {
        let progressPct: String = {
            guard !displayedChapters.isEmpty else { return "0%" }
            let pct = Double(currentChapterIndex + 1) / Double(displayedChapters.count) * 100.0
            return String(format: "%.1f%%", min(100, max(0, pct)))
        }()

        return HStack(spacing: 10) {
            Text(currentChapter?.title ?? "")
                .lineLimit(1)

            Spacer()

            Text("\(currentChapterIndex + 1)/\(max(1, displayedChapters.count)) · \(progressPct)")
                .monospacedDigit()
        }
        .font(.caption2)
        .foregroundStyle(palette.secondaryText)
        .padding(.horizontal, settings.horizontalMargin)
        .padding(.bottom, 6)
    }

    private var hudOverlay: some View {
        VStack(spacing: 0) {
            // Top Glass Bar
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(currentChapter?.title ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if book.fileFormat.lowercased() == "epub" {
                    Button {
                        withAnimation(.snappy) {
                            book.readingMode = (book.readingMode == .reflow) ? .original : .reflow
                        }
                    } label: {
                        Text(book.readingMode.displayName)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                } else if book.fileFormat.lowercased() == "online" {
                    Button {
                        Button {
                            reformatCurrentChapter()
                        } label: {
                            Label("一键重排当前章", systemImage: "text.alignleft")
                        }

                        if isCachingAllChapters {
                            cancelCacheAllChapters()
                        } else {
                            cacheAllOnlineChapters()
                        }
                    } label: {
                        Image(systemName: isCachingAllChapters ? "xmark.circle" : "arrow.down.circle")
                            .font(.headline)
                            .foregroundStyle(isCachingAllChapters ? Color.red : Color.primary)
                            .frame(width: 34, height: 34)
                    }

                    Button {
                        showChangeSource = true
                    } label: {
                        Label("换源", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }

                Menu {
                    Button {
                        Task { await runAIFilterOnCurrentChapter() }
                    } label: {
                        Label("AI 智能净化本章广告", systemImage: "wand.and.stars")
                    }

                    Button {
                        showReplaceRules = true
                    } label: {
                        Label("管理手动/正则替换规则", systemImage: "slider.horizontal.3")
                    }

                    if book.fileFormat.lowercased() == "online" {
                        Divider()
                        Button {
                            reformatCurrentChapter()
                        } label: {
                            Label("一键重排当前章", systemImage: "text.alignleft")
                        }

                        if isCachingAllChapters {
                            Button(role: .destructive) {
                                cancelCacheAllChapters()
                            } label: {
                                Label("取消全本缓存 (\(cacheAllProgress.done)/\(cacheAllProgress.total))", systemImage: "xmark.circle")
                            }
                        } else {
                            Button {
                                cacheAllOnlineChapters()
                            } label: {
                                Label("缓存全本章节", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "wand.and.stars")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                }

                Button {
                    addBookmark()
                } label: {
                    Image(systemName: isCurrentChapterBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 20, material: .ultraThinMaterial)
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer()

            if ttsManager.isActive && ttsManager.currentBookId == book.id {
                TTSPlayerOverlay(ttsManager: ttsManager, settings: settings)
                    .padding(.bottom, 10)
            }

            // Bottom Glass Bar
            VStack(spacing: 12) {
                if chapters.count > 1 {
                    HStack(spacing: 10) {
                        Button {
                            goToChapter(currentChapterIndex - 1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.semibold))
                        }
                        .disabled(currentChapterIndex <= 0)

                        Slider(
                            value: $chapterSliderValue,
                            in: 0...Double(max(1, chapters.count - 1)),
                            step: 1
                        ) { editing in
                            if !editing {
                                goToChapter(Int(chapterSliderValue))
                            }
                        }

                        Button {
                            goToChapter(currentChapterIndex + 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                        }
                        .disabled(currentChapterIndex >= chapters.count - 1)

                        Text("\(currentChapterIndex + 1)/\(chapters.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    hudActionButton(title: "目录", systemImage: "list.bullet") {
                        withAnimation(.snappy) {
                            showHUD = false
                            showLeftTOCDrawer = true
                        }
                    }
                    Spacer()
                    if ttsManager.isActive && ttsManager.currentBookId == book.id {
                        hudActionButton(
                            title: ttsManager.isPlaying ? "暂停朗读" : "继续朗读",
                            systemImage: ttsManager.isPlaying ? "pause.circle.fill" : "play.circle.fill"
                        ) {
                            ttsManager.togglePlayPause()
                        }
                        Spacer()
                        hudActionButton(title: "定位朗读", systemImage: "location.fill") {
                            jumpToActiveTTSLocation()
                        }
                        if ttsManager.currentChapterIndex != currentChapterIndex {
                            Spacer()
                            hudActionButton(title: "从本页播放", systemImage: "headphones") {
                                startTTS(fromParagraph: visibleParagraphIndex)
                            }
                        }
                    } else if book.lastTTSChapterIndex == currentChapterIndex && (book.lastTTSChapterIndex > 0 || book.lastTTSParagraphIndex > 0) {
                        hudActionButton(title: "继续播放", systemImage: "play.circle.fill") {
                            resumeSavedTTS()
                        }
                    } else {
                        hudActionButton(title: "从本页播放", systemImage: "headphones") {
                            startTTS(fromParagraph: visibleParagraphIndex)
                        }
                    }
                    Spacer()
                    hudActionButton(title: "排版", systemImage: "textformat.size") {
                        showSettings = true
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .glassCard(cornerRadius: 24, material: .ultraThinMaterial)
            .padding(.horizontal)
            .padding(.bottom, 12)
        }
    }

    private func hudActionButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.title3)
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(minWidth: 52)
        }
        .buttonStyle(.plain)
    }

    private var isCurrentChapterBookmarked: Bool {
        allBookmarks.contains { $0.chapterIndex == currentChapterIndex }
    }

    private func addBookmark() {
        let excerpt = currentChapter?.paragraphs.first ?? ""
        let bookmark = Bookmark(
            bookId: book.id,
            chapterIndex: currentChapterIndex,
            chapterTitle: currentChapter?.title ?? "第 \(currentChapterIndex + 1) 章",
            paragraphIndex: book.currentParagraphIndex,
            excerpt: String(excerpt.prefix(80))
        )
        modelContext.insert(bookmark)
    }

    private func goToChapter(_ index: Int) {
        guard chapters.indices.contains(index) else { return }
        currentChapterIndex = index
        chapterSliderValue = Double(index)
        visibleParagraphIndex = 0
        book.currentChapterIndex = index
        book.currentParagraphIndex = 0
        book.lastReadAt = .now
        book.readingProgress = chapters.count > 1 ? Double(index) / Double(chapters.count - 1) : 1.0
        try? modelContext.save()

        Task { await ensureOnlineChapterLoaded(at: index) }
    }

    private func jumpToActiveTTSLocation() {
        let targetChapter = ttsManager.currentChapterIndex
        guard chapters.indices.contains(targetChapter) else { return }
        if chapters[targetChapter].paragraphs.isEmpty,
           ttsManager.chapters.indices.contains(targetChapter),
           !ttsManager.chapters[targetChapter].paragraphs.isEmpty {
            applyLoadedParagraphs(ttsManager.chapters[targetChapter].paragraphs, at: targetChapter)
        }
        lastObservedTTSChapter = targetChapter
        currentChapterIndex = targetChapter
        chapterSliderValue = Double(targetChapter)
        book.currentChapterIndex = targetChapter
        book.currentParagraphIndex = ttsManager.currentParagraphIndex
        locateTTSTrigger = UUID()
        if book.fileFormat.lowercased() == "online" {
            Task { await ensureOnlineChapterLoaded(at: targetChapter) }
        }
    }

    private func resumeSavedTTS() {
        let targetChapter = max(0, min(book.lastTTSChapterIndex, max(0, chapters.count - 1)))
        lastObservedTTSChapter = targetChapter
        if targetChapter != currentChapterIndex {
            currentChapterIndex = targetChapter
            chapterSliderValue = Double(targetChapter)
        }
        configureTTSCallbacks()
        ttsManager.startReading(
            book: book,
            chapters: chapters,
            chapterIndex: targetChapter,
            paragraphIndex: book.lastTTSParagraphIndex,
            resumeFromTime: book.lastTTSAudioTime,
            coverImage: cachedCoverImage
        )
    }

    private func startTTS(fromParagraph paragraphIndex: Int) {
        guard chapters.indices.contains(currentChapterIndex),
              !chapters[currentChapterIndex].paragraphs.isEmpty else {
            showToast("当前章节尚未加载完成，请稍候")
            return
        }
        withAnimation(.snappy) {
            showHUD = false
        }
        let targetBook = book
        let targetChapters = chapters
        let targetChapterIdx = currentChapterIndex
        let targetCover = cachedCoverImage
        lastObservedTTSChapter = targetChapterIdx
        Task { @MainActor in
            configureTTSCallbacks()
            ttsManager.startReading(
                book: targetBook,
                chapters: targetChapters,
                chapterIndex: targetChapterIdx,
                paragraphIndex: paragraphIndex,
                resumeFromTime: 0,
                coverImage: targetCover
            )
        }
    }

    private func configureTTSCallbacks() {
        ttsManager.activeReplaceRules = replaceRules.map {
            ContentFilterService.ReplaceRuleSnapshot(pattern: $0.pattern, replacement: $0.replacement, isRegex: $0.isRegex, scope: $0.scope, isEnabled: $0.isEnabled)
        }
        ttsManager.onChapterOrParagraphChanged = { chIdx, paraIdx in
            let wasFollowingTTS = (lastObservedTTSChapter == nil || currentChapterIndex == lastObservedTTSChapter)
            let ttsChapterAdvanced = (lastObservedTTSChapter != chIdx)
            lastObservedTTSChapter = chIdx

            if ttsChapterAdvanced {
                Task { await ensureOnlineChapterLoaded(at: chIdx) }
            }

            if wasFollowingTTS {
                if currentChapterIndex != chIdx {
                    currentChapterIndex = chIdx
                    chapterSliderValue = Double(chIdx)
                }
                book.currentChapterIndex = chIdx
                book.currentParagraphIndex = paraIdx
                book.lastReadAt = .now
                if chapters.count > 1 {
                    book.readingProgress = Double(chIdx) / Double(chapters.count - 1)
                }
            }
        }
        ttsManager.onProgressPersisted = { chIdx, paraIdx, audioTime in
            book.lastTTSChapterIndex = chIdx
            book.lastTTSParagraphIndex = paraIdx
            book.lastTTSAudioTime = audioTime
            try? modelContext.save()
        }
        ttsManager.onNeedLoadOnlineChapter = { chIdx in
            await Task { @MainActor in
                await ensureOnlineChapterLoaded(at: chIdx)
                return displayedChapters.indices.contains(chIdx) ? displayedChapters[chIdx].paragraphs : nil
            }.value
        }
    }

    private func loadBook() async {
        do {
            let dir = book.bookDirectoryURL
            let coverURL = book.coverURL
            let format = book.fileFormat.lowercased()
            let title = book.title
            let author = book.author
            let desc = book.bookDescription
            let coverRel = book.coverRelativePath

            let (parsed, loadedCover) = try await Task.detached(priority: .userInitiated) {
                let epub: ParsedEPUB
                if format == "online" {
                    let tocItems = try OnlineBookCacheService.loadTOC(from: dir)
                    epub = OnlineBookCacheService.buildParsedOnlineBook(
                        bookDir: dir,
                        title: title,
                        author: author,
                        description: desc,
                        coverRelativePath: coverRel,
                        tocItems: tocItems
                    )
                } else if format == "txt" {
                    epub = try TXTParserService.loadParsedTXT(from: dir, title: title)
                } else {
                    epub = try EPUBParserService.loadParsedEPUB(from: dir)
                }
                let img = coverURL.flatMap { try? Data(contentsOf: $0) }.flatMap { UIImage(data: $0) }
                return (epub, img)
            }.value

            self.cachedCoverImage = loadedCover
            self.parsedEPUB = parsed
            refreshDisplayedChapters()
            var targetIndex = max(0, min(book.currentChapterIndex, max(0, parsed.chapters.count - 1)))
            if format != "online",
               targetIndex == 0,
               parsed.chapters.indices.contains(0),
               parsed.chapters[0].paragraphs.isEmpty,
               let firstContentIdx = parsed.chapters.firstIndex(where: { !$0.paragraphs.isEmpty }) {
                targetIndex = firstContentIdx
                book.currentChapterIndex = firstContentIdx
            }
            self.currentChapterIndex = targetIndex
            self.chapterSliderValue = Double(targetIndex)
            self.visibleParagraphIndex = book.currentParagraphIndex
            book.totalChapters = max(1, parsed.chapters.count)

            if format == "online" {
                await ensureOnlineChapterLoaded(at: targetIndex)
            }
        } catch {
            self.loadError = error.localizedDescription
        }
    }

    private func fetchCurrentBookSource() -> BookSource? {
        guard let sourceId = book.sourceId else { return nil }
        let descriptor = FetchDescriptor<BookSource>(
            predicate: #Predicate<BookSource> { $0.id == sourceId }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func ensureOnlineChapterLoaded(at index: Int) async {
        guard book.fileFormat.lowercased() == "online",
              let currentParsed = parsedEPUB,
              currentParsed.chapters.indices.contains(index) else {
            return
        }

        let dir = book.bookDirectoryURL

        // Warm adjacent cached chapters from disk if needed (works offline & even if source was removed)
        for adj in [index - 1, index + 1] where currentParsed.chapters.indices.contains(adj) {
            if currentParsed.chapters[adj].paragraphs.isEmpty {
                if let adjCached = await Task.detached(priority: .utility, operation: {
                    OnlineBookCacheService.loadChapterParagraphs(chapterIndex: adj, from: dir)
                }).value {
                    applyLoadedParagraphs(adjCached, at: adj)
                }
            }
        }

        // Fast check disk cache off main thread first before touching source or network
        if currentParsed.chapters[index].paragraphs.isEmpty {
            if let cached = await Task.detached(priority: .userInitiated, operation: {
                OnlineBookCacheService.loadChapterParagraphs(chapterIndex: index, from: dir)
            }).value {
                applyLoadedParagraphs(cached, at: index)
                onlineChapterError = nil
                if let source = fetchCurrentBookSource() {
                    scheduleUpcomingChaptersPrefetch(from: index, chapters: currentParsed.chapters, source: source.snapshot, directory: dir)
                }
                return
            }
        } else {
            if let source = fetchCurrentBookSource() {
                scheduleUpcomingChaptersPrefetch(from: index, chapters: currentParsed.chapters, source: source.snapshot, directory: dir)
            }
            return
        }

        guard let source = fetchCurrentBookSource() else {
            return
        }

        let sourceSnapshot = source.snapshot
        let chapterURL = currentParsed.chapters[index].href
        onlineChapterError = nil

        isFetchingOnlineChapter = true
        defer { isFetchingOnlineChapter = false }

        do {
            let paragraphs = try await Task.detached(priority: .userInitiated) {
                let paras = try await LegadoSourceEngine.fetchChapterContent(source: sourceSnapshot, chapterUrl: chapterURL)
                try? OnlineBookCacheService.saveChapterParagraphs(paras, chapterIndex: index, to: dir)
                return paras
            }.value

            applyLoadedParagraphs(paragraphs, at: index)
            onlineChapterError = nil
            scheduleUpcomingChaptersPrefetch(from: index, chapters: currentParsed.chapters, source: sourceSnapshot, directory: dir)
        } catch {
            onlineChapterError = error.localizedDescription
            showToast("章节加载失败，可点击「一键换源」")
        }
    }

    /// Prefetch at least the next 5 chapters in the background for smooth offline/page-turn reading.
    private func scheduleUpcomingChaptersPrefetch(
        from index: Int,
        chapters: [EPUBChapter],
        source: BookSourceSnapshot,
        directory: URL
    ) {
        prefetchChaptersTask?.cancel()
        let startIdx = index + 1
        let endIdx = min(chapters.count - 1, index + 5)
        guard startIdx <= endIdx else { return }

        let targets: [(Int, String)] = (startIdx...endIdx).compactMap { idx in
            guard chapters.indices.contains(idx), chapters[idx].paragraphs.isEmpty else { return nil }
            return (idx, chapters[idx].href)
        }
        guard !targets.isEmpty else { return }

        prefetchChaptersTask = Task { @MainActor in
            for (targetIdx, targetURL) in targets {
                if Task.isCancelled { return }
                let loaded: [String]? = await Task.detached(priority: .utility) {
                    if let existing = OnlineBookCacheService.loadChapterParagraphs(chapterIndex: targetIdx, from: directory) {
                        return existing
                    }
                    if let fetched = try? await LegadoSourceEngine.fetchChapterContent(source: source, chapterUrl: targetURL) {
                        try? OnlineBookCacheService.saveChapterParagraphs(fetched, chapterIndex: targetIdx, to: directory)
                        return fetched
                    }
                    return nil
                }.value
                if Task.isCancelled { return }
                if let loaded {
                    applyLoadedParagraphs(loaded, at: targetIdx)
                }
            }
        }
    }

    private func cacheAllOnlineChapters() {
        guard book.fileFormat.lowercased() == "online",
              let currentParsed = parsedEPUB else {
            return
        }
        guard !isCachingAllChapters else { return }
        guard let source = fetchCurrentBookSource() else {
            showToast("原书源不可用，请先点击「换源」后再缓存")
            return
        }

        let allChapters = currentParsed.chapters
        let total = allChapters.count
        guard total > 0 else {
            showToast("暂无可缓存章节")
            return
        }

        let sourceSnapshot = source.snapshot
        let dir = book.bookDirectoryURL
        isCachingAllChapters = true
        cacheAllProgress = (0, total)
        showToast("开始缓存全本共 \(total) 章…")

        cacheAllChaptersTask = Task { @MainActor in
            var cachedCount = 0
            var failedCount = 0
            for idx in 0..<total {
                if Task.isCancelled { break }
                if !allChapters[idx].paragraphs.isEmpty {
                    let existingOnDisk = await Task.detached(priority: .utility) {
                        OnlineBookCacheService.loadChapterParagraphs(chapterIndex: idx, from: dir) != nil
                    }.value
                    if !existingOnDisk {
                        let memParas = allChapters[idx].paragraphs
                        await Task.detached(priority: .utility) {
                            try? OnlineBookCacheService.saveChapterParagraphs(memParas, chapterIndex: idx, to: dir)
                        }.value
                    }
                    cachedCount += 1
                    cacheAllProgress = (idx + 1, total)
                    continue
                }

                let href = allChapters[idx].href
                let loaded: [String]? = await Task.detached(priority: .utility) {
                    if let existing = OnlineBookCacheService.loadChapterParagraphs(chapterIndex: idx, from: dir) {
                        return existing
                    }
                    if let fetched = try? await LegadoSourceEngine.fetchChapterContent(source: sourceSnapshot, chapterUrl: href), !fetched.isEmpty {
                        try? OnlineBookCacheService.saveChapterParagraphs(fetched, chapterIndex: idx, to: dir)
                        return fetched
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                    if Task.isCancelled { return nil }
                    if let retried = try? await LegadoSourceEngine.fetchChapterContent(source: sourceSnapshot, chapterUrl: href), !retried.isEmpty {
                        try? OnlineBookCacheService.saveChapterParagraphs(retried, chapterIndex: idx, to: dir)
                        return retried
                    }
                    return nil
                }.value

                if Task.isCancelled { break }
                if let loaded {
                    cachedCount += 1
                    // Only keep chapters near the current reading window in memory to avoid OOM & heavy UI reloads
                    if abs(idx - currentChapterIndex) <= 5 {
                        applyLoadedParagraphs(loaded, at: idx)
                    }
                } else {
                    failedCount += 1
                }
                cacheAllProgress = (idx + 1, total)
            }

            let wasCancelled = Task.isCancelled
            isCachingAllChapters = false
            if !wasCancelled {
                if failedCount == 0 {
                    showToast("全本 \(total) 章已全部缓存")
                } else {
                    showToast("已缓存 \(cachedCount) 章，\(failedCount) 章获取失败")
                }
            }
        }
    }

    private func cancelCacheAllChapters() {
        cacheAllChaptersTask?.cancel()
        cacheAllChaptersTask = nil
        isCachingAllChapters = false
        showToast("已取消全本缓存")
    }

    private func applyLoadedParagraphs(_ paragraphs: [String], at index: Int) {
        guard var currentParsed = parsedEPUB,
              currentParsed.chapters.indices.contains(index),
              currentParsed.chapters[index].paragraphs != paragraphs else { return }
        var updatedChapters = currentParsed.chapters
        updatedChapters[index].paragraphs = paragraphs
        currentParsed = ParsedEPUB(
            rootDirectory: currentParsed.rootDirectory,
            opfDirectory: currentParsed.opfDirectory,
            metadata: currentParsed.metadata,
            chapters: updatedChapters,
            toc: currentParsed.toc
        )
        self.parsedEPUB = currentParsed

        let filtered = ContentFilterService.applyRules(replaceRules, bookTitle: book.title, to: paragraphs)
        if displayedChapters.indices.contains(index) {
            displayedChapters[index].paragraphs = filtered
        } else {
            refreshDisplayedChapters()
        }
        if ttsManager.isActive && ttsManager.currentBookId == book.id {
            ttsManager.updateChapters(displayedChapters)
        }
    }

    private func refreshDisplayedChapters() {
        guard let raw = parsedEPUB?.chapters else {
            displayedChapters = []
            return
        }
        let rules = replaceRules
        let title = book.title
        displayedChapters = raw.map { ch in
            guard !ch.paragraphs.isEmpty else { return ch }
            var copy = ch
            copy.paragraphs = ContentFilterService.applyRules(rules, bookTitle: title, to: ch.paragraphs)
            return copy
        }
        if ttsManager.isActive && ttsManager.currentBookId == book.id {
            ttsManager.activeReplaceRules = rules.map {
                ContentFilterService.ReplaceRuleSnapshot(pattern: $0.pattern, replacement: $0.replacement, isRegex: $0.isRegex, scope: $0.scope, isEnabled: $0.isEnabled)
            }
            ttsManager.updateChapters(displayedChapters)
        }
    }

    private func reformatCurrentChapter() {
        guard let currentParsed = parsedEPUB,
              currentParsed.chapters.indices.contains(currentChapterIndex) else { return }
        let raw = currentParsed.chapters[currentChapterIndex].paragraphs
        guard !raw.isEmpty else { return }
        let reformatted = LegadoSourceEngine.reformatParagraphs(raw, maxLength: 180)
        applyLoadedParagraphs(reformatted, at: currentChapterIndex)
        if book.fileFormat.lowercased() == "online" {
            let rootDir = currentParsed.rootDirectory
            let chIdx = currentChapterIndex
            Task.detached(priority: .utility) {
                try? OnlineBookCacheService.saveChapterParagraphs(reformatted, chapterIndex: chIdx, to: rootDir)
            }
        }
        showToast("已重新排版当前章节（共 \(reformatted.count) 段）")
    }

    private func runAIFilterOnCurrentChapter() async {
        guard var currentParsed = parsedEPUB,
              currentParsed.chapters.indices.contains(currentChapterIndex) else { return }
        let rawParagraphs = currentParsed.chapters[currentChapterIndex].paragraphs
        guard !rawParagraphs.isEmpty else { return }

        isAIFiltering = true
        defer { isAIFiltering = false }

        let apiKey = KeychainService.loadAIFilterKey() ?? ""
        let baseURL = UserDefaults.standard.string(forKey: "aiFilter.baseURL") ?? "https://api.openai.com/v1"
        let model = UserDefaults.standard.string(forKey: "aiFilter.model") ?? "gpt-4o-mini"

        do {
            let result: (cleaned: [String], removedCount: Int)
            if !apiKey.isEmpty {
                result = try await ContentFilterService.aiFilterChapter(
                    paragraphs: rawParagraphs,
                    apiKey: apiKey,
                    baseURL: baseURL,
                    model: model
                )
            } else {
                result = ContentFilterService.heuristicStripAds(from: rawParagraphs)
            }

            var updatedChapters = currentParsed.chapters
            updatedChapters[currentChapterIndex].paragraphs = result.cleaned
            currentParsed = ParsedEPUB(
                rootDirectory: currentParsed.rootDirectory,
                opfDirectory: currentParsed.opfDirectory,
                metadata: currentParsed.metadata,
                chapters: updatedChapters,
                toc: currentParsed.toc
            )
            self.parsedEPUB = currentParsed
            applyLoadedParagraphs(result.cleaned, at: currentChapterIndex)
            if book.fileFormat.lowercased() == "online" {
                try? OnlineBookCacheService.saveChapterParagraphs(result.cleaned, chapterIndex: currentChapterIndex, to: book.bookDirectoryURL)
            }
            showToast(result.removedCount > 0 ? "已过滤 \(result.removedCount) 条广告段落" : "本章未发现明显广告")
        } catch {
            showToast("AI 净化失败：\(error.localizedDescription)")
        }
    }

    private func recordReadingSession() {
        let elapsed = Int(Date().timeIntervalSince(sessionStartTime))
        guard elapsed >= 5 else { return }
        sessionStartTime = .now
        let bookId = book.id
        let startOfDay = Calendar.current.startOfDay(for: .now)
        let descriptor = FetchDescriptor<ReadingSession>(
            predicate: #Predicate<ReadingSession> { $0.bookId == bookId && $0.startedAt >= startOfDay }
        )
        if let existing = try? modelContext.fetch(descriptor).first {
            existing.durationSeconds += elapsed
            existing.startedAt = .now
        } else {
            modelContext.insert(
                ReadingSession(
                    bookId: book.id,
                    bookTitle: book.title,
                    durationSeconds: elapsed,
                    startedAt: .now
                )
            )
        }
    }

    private func showToast(_ message: String) {
        withAnimation(.snappy) {
            readerToastMessage = message
        }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.snappy) {
                if readerToastMessage == message {
                    readerToastMessage = nil
                }
            }
        }
    }
}
