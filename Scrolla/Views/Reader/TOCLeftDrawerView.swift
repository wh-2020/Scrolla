import SwiftUI

struct TOCLeftDrawerView: View {
    let bookTitle: String
    let author: String
    let coverURL: URL?
    let remoteCoverURL: URL?
    let chapters: [EPUBChapter]
    let currentChapterIndex: Int
    let isOnlineBook: Bool
    let onSelectChapter: (Int) -> Void
    let onOpenBookmarksAndHighlights: () -> Void
    let onDismiss: () -> Void

    @State private var searchText = ""
    @State private var isReversed = false
    @State private var dragOffset: CGFloat = 0
    @State private var cachedIndices: Set<Int> = []

    private var displayedChapters: [EPUBChapter] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = isReversed ? Array(chapters.reversed()) : chapters
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        GeometryReader { geo in
            let drawerWidth = min(336, geo.size.width * 0.85)
            ZStack(alignment: .leading) {
                Color.black.opacity(0.36)
                    .ignoresSafeArea()
                    .onTapGesture { onDismiss() }

                VStack(spacing: 0) {
                    // Clean Apple Books-inspired Header
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            BookCoverView(
                                title: bookTitle,
                                author: author,
                                coverURL: coverURL,
                                remoteCoverURL: remoteCoverURL,
                                cornerRadius: 6
                            )
                            .frame(width: 38, height: 54)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(bookTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("共 \(chapters.count) 章 · 第 \(currentChapterIndex + 1) 章")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button {
                                onOpenBookmarksAndHighlights()
                            } label: {
                                Image(systemName: "bookmark")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .frame(width: 32, height: 32)
                                    .background(Color(.tertiarySystemFill), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }

                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("搜索章节", text: $searchText)
                                    .font(.subheadline)
                                    .textFieldStyle(.plain)
                                if !searchText.isEmpty {
                                    Button {
                                        searchText = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            Button {
                                isReversed.toggle()
                            } label: {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(isReversed ? Color.orange : Color.primary)
                                    .frame(width: 34, height: 34)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, max(14, geo.safeAreaInsets.top + 6))
                    .padding(.bottom, 12)

                    Divider()
                        .opacity(0.5)

                    ScrollViewReader { proxy in
                        VStack(spacing: 0) {
                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    ForEach(displayedChapters) { chapter in
                                        let isCurrent = chapter.index == currentChapterIndex
                                        let isCached = isOnlineBook && (!chapter.paragraphs.isEmpty || cachedIndices.contains(chapter.index))
                                        Button {
                                            onSelectChapter(chapter.index)
                                            onDismiss()
                                        } label: {
                                            HStack(spacing: 10) {
                                                RoundedRectangle(cornerRadius: 1.5)
                                                    .fill(isCurrent ? Color.orange : Color.clear)
                                                    .frame(width: 3, height: 18)

                                                Text(chapter.title)
                                                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                                    .foregroundStyle(isCurrent ? Color.orange : Color.primary)
                                                    .lineLimit(1)

                                                Spacer()

                                                if isCached && !isCurrent {
                                                    Circle()
                                                        .fill(Color.green.opacity(0.65))
                                                        .frame(width: 6, height: 6)
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 11)
                                            .background(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(isCurrent ? Color.orange.opacity(0.1) : Color.clear)
                                            )
                                            .padding(.horizontal, 8)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .id(chapter.index)
                                    }
                                }
                                .padding(.vertical, 8)
                            }
                            .onAppear {
                                DispatchQueue.main.async {
                                    proxy.scrollTo(currentChapterIndex, anchor: .center)
                                }
                            }
                            .task(id: chapters.count) {
                                guard isOnlineBook, let chaptersDir = chapters.first?.fileURL.deletingLastPathComponent() else { return }
                                let loaded = await Task.detached(priority: .utility) { () -> Set<Int> in
                                    let files = (try? FileManager.default.contentsOfDirectory(atPath: chaptersDir.path)) ?? []
                                    var indices = Set<Int>()
                                    indices.reserveCapacity(files.count)
                                    for name in files where name.hasSuffix(".json") {
                                        if let idx = Int(name.dropLast(5)) {
                                            indices.insert(idx)
                                        }
                                    }
                                    return indices
                                }.value
                                cachedIndices = loaded
                            }

                            Divider().opacity(0.5)

                            // Clean bottom bar with Locate Current Chapter
                            HStack {
                                Button {
                                    withAnimation(.snappy) {
                                        proxy.scrollTo(currentChapterIndex, anchor: .center)
                                    }
                                } label: {
                                    Label("定位当前章节", systemImage: "location.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.orange)
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                if isOnlineBook {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(Color.green.opacity(0.65))
                                            .frame(width: 6, height: 6)
                                        Text("已缓存")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, max(12, geo.safeAreaInsets.bottom + 4))
                        }
                    }
                }
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
                .background(.regularMaterial)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 24,
                        topTrailingRadius: 24,
                        style: .continuous
                    )
                )
                .shadow(color: .black.opacity(0.22), radius: 24, x: 6, y: 0)
                .ignoresSafeArea()
                .offset(x: min(0, dragOffset))
                .gesture(
                    DragGesture(minimumDistance: 15)
                        .onChanged { value in
                            if value.translation.width < 0 {
                                dragOffset = value.translation.width
                            }
                        }
                        .onEnded { value in
                            if value.translation.width < -80 {
                                onDismiss()
                            }
                            dragOffset = 0
                        }
                )
            }
        }
    }
}
