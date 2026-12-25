import SwiftData
import SwiftUI

struct BookListsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookList.updatedAt, order: .reverse) private var bookLists: [BookList]
    @Query(sort: \BookListItem.sortOrder) private var allItems: [BookListItem]

    var onSearchBookTitle: ((String) -> Void)?

    @State private var isShowingNewListAlert = false
    @State private var isShowingImportURLAlert = false
    @State private var importURL = ""
    @State private var isImporting = false
    @State private var importResultMessage: String?
    @State private var newListTitle = ""
    @State private var newListSummary = ""

    var body: some View {
        List {
            if bookLists.isEmpty {
                ContentUnavailableView(
                    "暂无书单",
                    systemImage: "text.book.closed",
                    description: Text("点击右上角或下方按钮创建你的专属书单。")
                )
            } else {
                ForEach(bookLists) { list in
                    let items = allItems.filter { $0.bookListId == list.id }
                    NavigationLink {
                        BookListDetailView(bookList: list, onSearchBookTitle: onSearchBookTitle)
                    } label: {
                        HStack(spacing: 14) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(hex: list.coverColorHex) ?? .orange)
                                .frame(width: 48, height: 64)
                                .overlay {
                                    Image(systemName: list.isBuiltIn ? "star.fill" : "books.vertical.fill")
                                        .foregroundStyle(.white.opacity(0.9))
                                        .font(.title3)
                                }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(list.title)
                                        .font(.headline)
                                    if list.isBuiltIn {
                                        Text("精选")
                                            .font(.caption2.weight(.medium))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.orange.opacity(0.16), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                }
                                if !list.summary.isEmpty {
                                    Text(list.summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Text("\(items.count) 本书")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        let list = bookLists[idx]
                        let items = allItems.filter { $0.bookListId == list.id }
                        for item in items { modelContext.delete(item) }
                        modelContext.delete(list)
                    }
                }
            }

            Section {
                Button {
                    isShowingNewListAlert = true
                } label: {
                    Label("新建自定义书单", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.medium))
                }

                Button {
                    isShowingImportURLAlert = true
                } label: {
                    HStack {
                        Label("网络导入书单 / 书源合集 (JSON)", systemImage: "link.badge.plus")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        if isImporting { ProgressView() }
                    }
                }
                .disabled(isImporting)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 8, for: .scrollContent)
        .onAppear {
            removeLegacyBuiltInBookLists()
        }
        .alert("网络导入 JSON", isPresented: $isShowingImportURLAlert) {
            TextField("粘贴书单或 Legado 书源 JSON 链接", text: $importURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { importURL = "" }
            Button("导入") {
                let target = importURL
                importURL = ""
                Task { await importFromURL(target) }
            }
        } message: {
            Text("自动识别书单 JSON 与 Legado 书源合集 JSON。")
        }
        .alert("导入结果", isPresented: .init(
            get: { importResultMessage != nil },
            set: { if !$0 { importResultMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importResultMessage ?? "")
        }
        .alert("新建书单", isPresented: $isShowingNewListAlert) {
            TextField("书单名称（如：熬夜必看神作）", text: $newListTitle)
            TextField("简介（可选）", text: $newListSummary)
            Button("取消", role: .cancel) {
                newListTitle = ""
                newListSummary = ""
            }
            Button("创建") {
                let title = newListTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                let palette = ["#FF6B35", "#3A86FF", "#2EC4B6", "#8338EC", "#E63946"]
                let colorHex = palette[bookLists.count % palette.count]
                modelContext.insert(
                    BookList(
                        title: title,
                        summary: newListSummary.trimmingCharacters(in: .whitespacesAndNewlines),
                        coverColorHex: colorHex,
                        isBuiltIn: false
                    )
                )
                newListTitle = ""
                newListSummary = ""
            }
        }
    }

    private func removeLegacyBuiltInBookLists() {
        for list in bookLists where list.isBuiltIn {
            let items = allItems.filter { $0.bookListId == list.id }
            for item in items { modelContext.delete(item) }
            modelContext.delete(list)
        }
    }

    private func importFromURL(_ urlString: String) async {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            importResultMessage = "无效的链接地址"
            return
        }
        isImporting = true
        defer { isImporting = false }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 45
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                importResultMessage = "请求失败，请检查网络连接"
                return
            }

            // 1. Check if it's a Legado book source JSON array (e.g. yck-novel.json)
            if let dtos = try? OnlineBookService.parseLegadoSources(from: data), !dtos.isEmpty {
                let existingSources = (try? modelContext.fetch(FetchDescriptor<BookSource>())) ?? []
                var map = Dictionary(existingSources.map { ("\($0.url)|\($0.name)", $0) }, uniquingKeysWith: { first, _ in first })
                var count = 0
                for dto in dtos {
                    guard let name = dto.bookSourceName, let sUrl = dto.bookSourceUrl, !name.isEmpty, !sUrl.isEmpty else { continue }
                    let key = "\(sUrl)|\(name)"
                    if let existing = map[key] {
                        existing.applyDTO(dto)
                    } else {
                        let src = BookSource(
                            name: name,
                            url: sUrl,
                            group: (dto.bookSourceGroup?.isEmpty == false ? dto.bookSourceGroup! : "网络导入"),
                            isEnabled: dto.enabled ?? true,
                            searchPath: dto.searchUrl ?? "/search?q={key}"
                        )
                        src.applyDTO(dto)
                        modelContext.insert(src)
                        map[key] = src
                    }
                    count += 1
                }
                importResultMessage = "识别为 Legado 书源合集，已成功导入/更新 \(count) 条书源到「书源管理」。"
                return
            }

            // 2. Otherwise try decoding as Scrolla BookList JSON
            struct ImportedBookItem: Decodable {
                let title: String
                let author: String?
                let intro: String?
            }
            struct ImportedBookList: Decodable {
                let title: String
                let summary: String?
                let items: [ImportedBookItem]?
                let books: [ImportedBookItem]?
            }

            let decoder = JSONDecoder()
            let lists: [ImportedBookList]
            if let arr = try? decoder.decode([ImportedBookList].self, from: data) {
                lists = arr
            } else {
                lists = [try decoder.decode(ImportedBookList.self, from: data)]
            }
            for item in lists {
                let list = BookList(title: item.title, summary: item.summary ?? "", isBuiltIn: false)
                modelContext.insert(list)
                for (idx, b) in (item.items ?? item.books ?? []).enumerated() {
                    modelContext.insert(
                        BookListItem(
                            bookListId: list.id,
                            title: b.title,
                            author: b.author ?? "未知作者",
                            intro: b.intro ?? "",
                            sourceName: "网络导入",
                            sortOrder: idx
                        )
                    )
                }
            }
            importResultMessage = "成功导入 \(lists.count) 个书单。"
        } catch {
            importResultMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}

struct BookListDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \BookListItem.sortOrder) private var allItems: [BookListItem]

    let bookList: BookList
    var onSearchBookTitle: ((String) -> Void)?

    @State private var isShowingAddItemAlert = false
    @State private var newBookTitle = ""
    @State private var newBookAuthor = ""
    @State private var newBookIntro = ""

    private var items: [BookListItem] {
        allItems.filter { $0.bookListId == bookList.id }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(bookList.title)
                        .font(.title3.weight(.bold))
                    if !bookList.summary.isEmpty {
                        Text(bookList.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("共 \(items.count) 本 · 点击任意书籍可立即搜书")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
            }

            Section("书单书籍") {
                if items.isEmpty {
                    Text("书单暂无书籍，点击右上角「+」添加。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        Button {
                            onSearchBookTitle?(item.title)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                BookCoverView(
                                    title: item.title,
                                    author: item.author,
                                    coverURL: item.coverUrl.flatMap(URL.init(string:)),
                                    cornerRadius: 6
                                )
                                .frame(width: 44, height: 62)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(item.author)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if !item.intro.isEmpty {
                                        Text(item.intro)
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(2)
                                    }
                                }

                                Spacer()

                                Image(systemName: "magnifyingglass")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            modelContext.delete(items[idx])
                        }
                    }
                }
            }
        }
        .navigationTitle(bookList.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingAddItemAlert = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .alert("添加书籍到书单", isPresented: $isShowingAddItemAlert) {
            TextField("书名", text: $newBookTitle)
            TextField("作者（可选）", text: $newBookAuthor)
            TextField("推荐语（可选）", text: $newBookIntro)
            Button("取消", role: .cancel) {
                newBookTitle = ""
                newBookAuthor = ""
                newBookIntro = ""
            }
            Button("添加") {
                let t = newBookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return }
                modelContext.insert(
                    BookListItem(
                        bookListId: bookList.id,
                        title: t,
                        author: newBookAuthor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未知作者" : newBookAuthor,
                        intro: newBookIntro.trimmingCharacters(in: .whitespacesAndNewlines),
                        sourceName: "手动添加",
                        sortOrder: items.count
                    )
                )
                bookList.updatedAt = .now
                newBookTitle = ""
                newBookAuthor = ""
                newBookIntro = ""
            }
        }
    }
}

private extension Color {
    init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
