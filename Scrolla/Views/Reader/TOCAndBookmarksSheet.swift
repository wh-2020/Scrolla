import SwiftData
import SwiftUI

struct TOCAndBookmarksSheet: View {
    let book: Book
    let toc: [EPUBTOCItem]
    let currentChapterIndex: Int
    let bookmarks: [Bookmark]
    let highlights: [ReadingHighlight]
    let onSelectChapter: (Int) -> Void
    let onDeleteBookmark: (Bookmark) -> Void
    let onDeleteHighlight: (ReadingHighlight) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0
    @State private var collapsedIds: Set<String> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("视图", selection: $selectedTab) {
                    Text("目录").tag(0)
                    Text("书签 (\(bookmarks.count))").tag(1)
                    Text("划线 (\(highlights.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()

                if selectedTab == 0 {
                    tocList
                } else if selectedTab == 1 {
                    bookmarksList
                } else {
                    highlightsList
                }
            }
            .navigationTitle(book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                collapsedIds = book.collapsedTOCIds
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
    }

    private var tocList: some View {
        List {
            ForEach(toc) { item in
                TOCRowView(
                    item: item,
                    depth: 0,
                    currentChapterIndex: currentChapterIndex,
                    collapsedIds: $collapsedIds,
                    onToggleCollapse: { id in
                        if collapsedIds.contains(id) {
                            collapsedIds.remove(id)
                        } else {
                            collapsedIds.insert(id)
                        }
                        book.collapsedTOCIds = collapsedIds
                    },
                    onSelect: { spineIdx in
                        onSelectChapter(spineIdx)
                        dismiss()
                    }
                )
            }
        }
        .listStyle(.plain)
    }

    private var bookmarksList: some View {
        Group {
            if bookmarks.isEmpty {
                ContentUnavailableView("暂无书签", systemImage: "bookmark", description: Text("点击阅读页右上角书签图标即可添加。"))
            } else {
                List {
                    ForEach(bookmarks) { bookmark in
                        Button {
                            onSelectChapter(bookmark.chapterIndex)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(bookmark.chapterTitle)
                                    .font(.headline)
                                if !bookmark.excerpt.isEmpty {
                                    Text(bookmark.excerpt)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Text(bookmark.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                onDeleteBookmark(bookmark)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var highlightsList: some View {
        Group {
            if highlights.isEmpty {
                ContentUnavailableView("暂无划线笔记", systemImage: "highlighter", description: Text("长按正文选中文字后点击「划线笔记」即可保存。"))
            } else {
                List {
                    ForEach(highlights) { item in
                        Button {
                            onSelectChapter(item.chapterIndex)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.selectedText)
                                    .font(.subheadline)
                                    .lineLimit(3)
                                if !item.note.isEmpty {
                                    Text(item.note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                onDeleteHighlight(item)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

private struct TOCRowView: View {
    let item: EPUBTOCItem
    let depth: Int
    let currentChapterIndex: Int
    @Binding var collapsedIds: Set<String>
    let onToggleCollapse: (String) -> Void
    let onSelect: (Int) -> Void

    private var isCollapsed: Bool {
        collapsedIds.contains(item.id)
    }

    private var isCurrent: Bool {
        item.spineIndex == currentChapterIndex
    }

    var body: some View {
        HStack(spacing: 8) {
            if !item.children.isEmpty {
                Button {
                    withAnimation(.snappy) {
                        onToggleCollapse(item.id)
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 22)
            }

            Button {
                if let idx = item.spineIndex {
                    onSelect(idx)
                }
            } label: {
                HStack {
                    Text(item.title)
                        .font(depth == 0 ? .body : .subheadline)
                        .fontWeight(isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(depth) * 16)

        if !isCollapsed {
            ForEach(item.children) { child in
                TOCRowView(
                    item: child,
                    depth: depth + 1,
                    currentChapterIndex: currentChapterIndex,
                    collapsedIds: $collapsedIds,
                    onToggleCollapse: onToggleCollapse,
                    onSelect: onSelect
                )
            }
        }
    }
}
