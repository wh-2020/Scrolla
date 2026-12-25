import SwiftData
import SwiftUI

struct OnlineBookDetailSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var existingBooks: [Book]
    @Query private var bookLists: [BookList]

    let result: LegadoSearchResult
    let source: BookSource?
    var alternativeResults: [LegadoSearchResult] = []
    var allSources: [BookSource] = []

    @State private var activeResult: LegadoSearchResult?
    @State private var bookInfo: LegadoBookInfo?
    @State private var tocItems: [LegadoChapterItem] = []
    @State private var isLoadingInfo = false
    @State private var isAddingToShelf = false
    @State private var errorMessage: String?
    @State private var addedBook: Book?
    @State private var showReader = false
    @State private var showAddToBookList = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 16) {
                        if let coverStr = bookInfo?.coverUrl ?? result.coverUrl,
                           let coverURL = URL(string: coverStr) {
                            AsyncImage(url: coverURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                default:
                                    BookCoverView(title: result.title, author: result.author, coverURL: nil, cornerRadius: 8)
                                }
                            }
                            .frame(width: 96, height: 136)
                        } else {
                            BookCoverView(title: result.title, author: result.author, coverURL: nil, cornerRadius: 8)
                                .frame(width: 96, height: 136)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(bookInfo?.title ?? result.title)
                                .font(.title3.weight(.bold))
                            Text(bookInfo?.author ?? result.author)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("书源：\(currentResult.sourceName)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            if !alternativeResults.isEmpty {
                                Menu {
                                    Button("\(result.sourceName)（推荐）") {
                                        switchResult(result)
                                    }
                                    ForEach(alternativeResults) { alt in
                                        Button(alt.sourceName) {
                                            switchResult(alt)
                                        }
                                    }
                                } label: {
                                    Label("切换书源（共 \(1 + alternativeResults.count) 个）", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption.weight(.medium))
                                }
                            }
                            if let last = (bookInfo?.lastChapter.isEmpty == false ? bookInfo?.lastChapter : result.lastChapter), !last.isEmpty {
                                Text("最新：\(last)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }

                    if isLoadingInfo {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在解析书籍详情与目录…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    let intro = (bookInfo?.intro.isEmpty == false ? bookInfo?.intro : result.intro) ?? ""
                    if !intro.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("简介")
                                .font(.headline)
                            Text(intro)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .lineSpacing(4)
                        }
                    }

                    HStack(spacing: 12) {
                        Button {
                            Task { await addToShelf(openImmediately: false) }
                        } label: {
                            HStack {
                                if isAddingToShelf { ProgressView() }
                                Text(existingShelfBook != nil ? "已在书架" : "加入书架")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(isAddingToShelf || existingShelfBook != nil)

                        Button {
                            Task { await addToShelf(openImmediately: true) }
                        } label: {
                            Text("立即阅读")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(Color(.systemBackground))
                        }
                        .disabled(isAddingToShelf)
                    }

                    if !bookLists.isEmpty {
                        Button {
                            showAddToBookList = true
                        } label: {
                            Label("收藏到书单", systemImage: "text.badge.plus")
                                .font(.subheadline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                    }

                    if !tocItems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("目录预览（共 \(tocItems.count) 章）")
                                .font(.headline)
                            ForEach(tocItems.prefix(20)) { ch in
                                HStack {
                                    Text(ch.title)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                                Divider()
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("书籍详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                await loadDetails()
            }
            .confirmationDialog("添加到书单", isPresented: $showAddToBookList) {
                ForEach(bookLists) { list in
                    Button(list.title) {
                        modelContext.insert(
                            BookListItem(
                                bookListId: list.id,
                                title: bookInfo?.title ?? result.title,
                                author: bookInfo?.author ?? result.author,
                                intro: bookInfo?.intro ?? result.intro,
                                bookUrl: result.bookUrl,
                                sourceName: result.sourceName,
                                sourceUrl: source?.url,
                                coverUrl: bookInfo?.coverUrl ?? result.coverUrl
                            )
                        )
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .fullScreenCover(isPresented: $showReader) {
                if let book = addedBook ?? existingShelfBook {
                    ReaderContainerView(book: book)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
    }

    private var currentResult: LegadoSearchResult {
        activeResult ?? result
    }

    private var currentSource: BookSource? {
        if let active = activeResult {
            return allSources.first(where: { $0.id == active.sourceId }) ?? source
        }
        return source
    }

    private var existingShelfBook: Book? {
        OnlineBookCacheService.findExistingBook(
            title: bookInfo?.title ?? currentResult.title,
            author: bookInfo?.author ?? currentResult.author,
            in: existingBooks
        )
    }

    private func switchResult(_ newResult: LegadoSearchResult) {
        activeResult = newResult
        bookInfo = nil
        tocItems = []
        errorMessage = nil
        Task { await loadDetails() }
    }

    private func loadDetails() async {
        let candidates = [result] + alternativeResults
        let startIdx = candidates.firstIndex(where: { $0.id == currentResult.id }) ?? 0

        isLoadingInfo = true
        defer { isLoadingInfo = false }
        errorMessage = nil

        for candidate in candidates[startIdx...].prefix(4) {
            guard let source = allSources.first(where: { $0.id == candidate.sourceId }) ?? currentSource else {
                continue
            }
            let snapshot = source.snapshot
            do {
                let (info, toc) = try await Task.detached(priority: .userInitiated) {
                    let info = try await LegadoSourceEngine.fetchBookInfo(
                        source: snapshot,
                        bookUrl: candidate.bookUrl,
                        fallbackTitle: candidate.title,
                        fallbackAuthor: candidate.author
                    )
                    let toc = try await LegadoSourceEngine.fetchTOC(source: snapshot, tocUrl: info.tocUrl)
                    return (info, toc)
                }.value

                if !toc.isEmpty {
                    if candidate.id != currentResult.id {
                        self.activeResult = candidate
                    }
                    self.bookInfo = info
                    self.tocItems = toc
                    return
                } else {
                    source.lastCheckTime = .now
                    source.lastCheckLatencyMs = nil
                }
            } catch {
                source.lastCheckTime = .now
                source.lastCheckLatencyMs = nil
                self.errorMessage = "\(candidate.sourceName) 解析失败：\(error.localizedDescription)"
            }
        }
    }

    private func addToShelf(openImmediately: Bool) async {
        if let existing = existingShelfBook {
            addedBook = existing
            if openImmediately { showReader = true }
            return
        }
        guard let source = currentSource else { return }
        let snapshot = source.snapshot
        let targetResult = currentResult
        isAddingToShelf = true
        defer { isAddingToShelf = false }

        do {
            var chapters = tocItems
            var info = bookInfo
            if info == nil || chapters.isEmpty {
                let existingInfo = info
                let existingChapters = chapters
                let fetched = try await Task.detached(priority: .userInitiated) {
                    let resolvedInfo: LegadoBookInfo
                    if let existingInfo {
                        resolvedInfo = existingInfo
                    } else {
                        resolvedInfo = try await LegadoSourceEngine.fetchBookInfo(
                            source: snapshot,
                            bookUrl: targetResult.bookUrl,
                            fallbackTitle: targetResult.title,
                            fallbackAuthor: targetResult.author
                        )
                    }
                    let resolvedToc: [LegadoChapterItem]
                    if !existingChapters.isEmpty {
                        resolvedToc = existingChapters
                    } else {
                        resolvedToc = try await LegadoSourceEngine.fetchTOC(source: snapshot, tocUrl: resolvedInfo.tocUrl)
                    }
                    return (resolvedInfo, resolvedToc)
                }.value
                info = fetched.0
                chapters = fetched.1
            }

            let resolvedTitle = info?.title ?? targetResult.title
            let resolvedAuthor = info?.author ?? targetResult.author
            if let duplicate = OnlineBookCacheService.findExistingBook(title: resolvedTitle, author: resolvedAuthor, in: existingBooks) {
                addedBook = duplicate
                if openImmediately { showReader = true }
                return
            }

            let bookId = UUID()
            let (relPath, dirURL) = try OnlineBookCacheService.createBookDirectory(bookId: bookId)
            try OnlineBookCacheService.saveTOC(chapters, to: dirURL)
            let coverUrlStr = info?.coverUrl ?? targetResult.coverUrl

            let book = Book(
                id: bookId,
                title: resolvedTitle,
                author: resolvedAuthor,
                bookDescription: info?.intro ?? targetResult.intro,
                folderRelativePath: relPath,
                coverRelativePath: nil,
                fileFormat: "online",
                fileSize: 0,
                totalChapters: max(1, chapters.count),
                sourceId: source.id,
                bookUrl: targetResult.bookUrl,
                tocUrl: info?.tocUrl,
                coverUrlString: coverUrlStr,
                latestChapterTitle: chapters.last?.title
            )
            modelContext.insert(book)
            addedBook = book
            if openImmediately {
                showReader = true
            }

            // Download cover in background so slow/timeout CDNs never block adding to shelf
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
            errorMessage = "加入书架失败：\(error.localizedDescription)"
        }
    }
}
