import SwiftData
import SwiftUI

struct BookSourcesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \BookSource.createdAt) private var sources: [BookSource]

    enum SourceStatusFilter: String, CaseIterable {
        case all = "全部状态"
        case enabled = "已启用"
        case disabled = "已禁用"
        case hasExplore = "有发现"
        case verified = "已测速"
    }

    @State private var searchText = ""
    @State private var selectedGroup = "全部"
    @State private var statusFilter: SourceStatusFilter = .all
    @State private var isShowingAddSheet = false
    @State private var isShowingImportURLAlert = false
    @State private var isShowingPasteJSONSheet = false
    @State private var isShowingClearConfirm = false
    @State private var importJSONURL = ""
    @State private var pastedJSONText = ""
    @State private var importStatusMessage: String?
    @State private var isImportingURL = false
    @State private var isBatchTesting = false
    @State private var batchTestProgress: String?

    @State private var newName = ""
    @State private var newURL = ""
    @State private var newGroup = "文学"

    private var groups: [String] {
        let unique = Array(Set(sources.map(\.group))).sorted()
        return ["全部"] + unique
    }

    private var filteredSources: [BookSource] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sources.filter { src in
            let matchesGroup = selectedGroup == "全部" || src.group == selectedGroup
            let matchesStatus: Bool = switch statusFilter {
            case .all: true
            case .enabled: src.isEnabled
            case .disabled: !src.isEnabled
            case .hasExplore: !src.exploreUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .verified: src.lastCheckLatencyMs != nil
            }
            let matchesQuery = q.isEmpty
                || src.name.lowercased().contains(q)
                || src.url.lowercased().contains(q)
                || src.group.lowercased().contains(q)
            return matchesGroup && matchesStatus && matchesQuery
        }
    }

    private var enabledCount: Int {
        sources.filter(\.isEnabled).count
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("分组")
                    Spacer()
                    Picker("分组", selection: $selectedGroup) {
                        ForEach(groups, id: \.self) { group in
                            Text(group).tag(group)
                        }
                    }
                    .labelsHidden()
                }

                HStack {
                    Text("状态筛选")
                    Spacer()
                    Picker("状态筛选", selection: $statusFilter) {
                        ForEach(SourceStatusFilter.allCases, id: \.self) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .labelsHidden()
                }

                if let batchTestProgress {
                    HStack(spacing: 8) {
                        if isBatchTesting { ProgressView().controlSize(.small) }
                        Text(batchTestProgress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                ForEach(filteredSources) { source in
                    NavigationLink {
                        BookSourceDetailView(source: source)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: source.ruleSearchJSON.isEmpty ? "globe" : "bolt.horizontal.circle.fill")
                                .font(.title3)
                                .foregroundStyle(source.ruleSearchJSON.isEmpty ? Color.secondary : Color.accentColor)
                                .frame(width: 32, height: 32)
                                .background(Color.secondary.opacity(0.1), in: Circle())

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(source.name)
                                        .font(.body.weight(.medium))
                                    if let ms = source.lastCheckLatencyMs {
                                        Text("\(ms)ms")
                                            .font(.caption2.monospacedDigit())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.green.opacity(0.15), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text("\(source.group) · \(source.url)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer()

                            Toggle("", isOn: Binding(
                                get: { source.isEnabled },
                                set: { source.isEnabled = $0 }
                            ))
                            .labelsHidden()
                        }
                        .padding(.vertical, 2)
                    }
                }
                .onDelete { offsets in
                    for idx in offsets {
                        modelContext.delete(filteredSources[idx])
                    }
                }
            } header: {
                Text("\(filteredSources.count) 个书源")
            } footer: {
                Text("共 \(sources.count) 个书源，\(enabledCount) 个已启用。支持导入标准 Legado JSON 书源链接或粘贴 JSON。")
            }
        }
        .ttsMiniPlayerBottomInset()
        .navigationTitle("书源")
        .searchable(text: $searchText, prompt: "名称、地址或分组")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        for src in filteredSources { src.isEnabled = true }
                    } label: {
                        Label("启用当前筛选 (\(filteredSources.count))", systemImage: "checkmark.circle")
                    }

                    Button {
                        for src in filteredSources { src.isEnabled = false }
                    } label: {
                        Label("禁用当前筛选 (\(filteredSources.count))", systemImage: "nosign")
                    }

                    Divider()

                    Button {
                        Task { await batchTestFilteredSources(autoDisableFailed: true) }
                    } label: {
                        Label("批量测速并自动禁用失效源", systemImage: "speedometer")
                    }
                    .disabled(isBatchTesting || filteredSources.isEmpty)

                    Button {
                        for src in sources {
                            let failedCheck = src.lastCheckTime != nil && src.lastCheckLatencyMs == nil
                            let incomplete = src.ruleSearchJSON.isEmpty || src.ruleTocJSON.isEmpty || src.ruleContentJSON.isEmpty
                            if failedCheck || incomplete {
                                src.isEnabled = false
                            }
                        }
                    } label: {
                        Label("一键禁用失效/不完整书源", systemImage: "exclamationmark.triangle")
                    }

                    Divider()

                    Button(role: .destructive) {
                        isShowingClearConfirm = true
                    } label: {
                        Label("删除当前筛选书源", systemImage: "trash")
                    }
                    .disabled(filteredSources.isEmpty)
                } label: {
                    Image(systemName: "checklist")
                }

                Menu {
                    Button {
                        isShowingAddSheet = true
                    } label: {
                        Label("手动添加书源", systemImage: "plus")
                    }

                    Button {
                        isShowingImportURLAlert = true
                    } label: {
                        Label("网络导入 Legado JSON 书源", systemImage: "link.badge.plus")
                    }

                    Button {
                        isShowingPasteJSONSheet = true
                    } label: {
                        Label("粘贴 JSON 导入书源", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    if isImportingURL {
                        ProgressView()
                    } else {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .confirmationDialog("确认删除当前筛选的 \(filteredSources.count) 个书源？", isPresented: $isShowingClearConfirm, titleVisibility: .visible) {
            Button("删除 \(filteredSources.count) 个书源", role: .destructive) {
                for src in filteredSources {
                    modelContext.delete(src)
                }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("导入 Legado JSON 书源", isPresented: $isShowingImportURLAlert) {
            TextField("粘贴 GitHub / jsDelivr 的 .json 链接", text: $importJSONURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) { importJSONURL = "" }
            Button("导入") {
                let target = importJSONURL
                importJSONURL = ""
                Task { await importFromURL(target) }
            }
        } message: {
            Text("支持标准开源阅读（Legado）JSON 格式书源数组链接。")
        }
        .alert("书源导入结果", isPresented: .init(
            get: { importStatusMessage != nil },
            set: { if !$0 { importStatusMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importStatusMessage ?? "")
        }
        .sheet(isPresented: $isShowingPasteJSONSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("粘贴标准 Legado 书源 JSON（支持单条对象或数组）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $pastedJSONText)
                        .font(.system(.caption, design: .monospaced))
                        .padding(8)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding()
                .navigationTitle("粘贴 JSON 书源")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { isShowingPasteJSONSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("导入") {
                            importFromPastedJSON(pastedJSONText)
                            pastedJSONText = ""
                            isShowingPasteJSONSheet = false
                        }
                        .disabled(pastedJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingAddSheet) {
            NavigationStack {
                Form {
                    Section("书源信息") {
                        TextField("书源名称", text: $newName)
                        TextField("站点地址（如：https://example.com）", text: $newURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("分组（如：文学 / 科幻）", text: $newGroup)
                    }
                }
                .navigationTitle("添加书源")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { isShowingAddSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let url = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            let grp = newGroup.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !name.isEmpty, !url.isEmpty {
                                modelContext.insert(
                                    BookSource(
                                        name: name,
                                        url: url,
                                        group: grp.isEmpty ? "默认" : grp
                                    )
                                )
                            }
                            newName = ""
                            newURL = ""
                            isShowingAddSheet = false
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
            .presentationBackground(.ultraThinMaterial)
        }
        .onAppear {
            seedRealDefaultSourcesIfNeeded()
        }
    }

    private func batchTestFilteredSources(autoDisableFailed: Bool = false) async {
        let targets = Array(filteredSources.prefix(30))
        guard !targets.isEmpty else { return }
        isBatchTesting = true
        batchTestProgress = "正在并发测速 \(targets.count) 个书源…"

        let snapshots = targets.map { ($0.id, $0.snapshot) }
        var passed = 0
        var disabled = 0
        await withTaskGroup(of: (UUID, Int, Int, String?).self) { group in
            for (id, snap) in snapshots {
                group.addTask {
                    await Task.detached(priority: .utility) {
                        let res = await LegadoSourceEngine.testSource(snap, keyword: "斗罗")
                        return (id, res.latencyMs, res.count, res.error)
                    }.value
                }
            }
            for await (id, ms, count, err) in group {
                if let src = targets.first(where: { $0.id == id }) {
                    src.lastCheckTime = .now
                    if err == nil && count > 0 {
                        src.lastCheckLatencyMs = ms
                        BookSourceHealthService.recordSuccess(sourceId: id)
                        passed += 1
                    } else {
                        src.lastCheckLatencyMs = nil
                        if autoDisableFailed || BookSourceHealthService.recordFailure(sourceId: id) {
                            src.isEnabled = false
                            disabled += 1
                        }
                    }
                }
            }
        }

        batchTestProgress = disabled > 0
            ? "测速完成：\(passed)/\(targets.count) 可用，已自动禁用 \(disabled) 个失效源"
            : "测速完成：\(passed)/\(targets.count) 个书源可用"
        isBatchTesting = false
    }

    private func seedRealDefaultSourcesIfNeeded() {
        // Clean up any legacy placeholder .local or default Gutendex sources
        for src in sources where src.url.contains(".scrolla.local") || src.url.contains("gutendex.com") {
            modelContext.delete(src)
        }
    }

    private func importFromURL(_ urlString: String) async {
        isImportingURL = true
        defer { isImportingURL = false }
        do {
            let dtos = try await OnlineBookService.importLegadoSources(from: urlString)
            let added = mergeLegadoDTOs(dtos)
            importStatusMessage = "成功解析 \(dtos.count) 条书源，新增/更新 \(added) 条（含完整搜索/目录/正文规则）。"
        } catch {
            importStatusMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func importFromPastedJSON(_ raw: String) {
        guard let data = raw.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else {
            importStatusMessage = "无效的文本编码"
            return
        }
        do {
            let dtos = try OnlineBookService.parseLegadoSources(from: data)
            let added = mergeLegadoDTOs(dtos)
            importStatusMessage = "成功解析 \(dtos.count) 条书源，新增/更新 \(added) 条。"
        } catch {
            importStatusMessage = "JSON 解析失败：\(error.localizedDescription)"
        }
    }

    private func mergeLegadoDTOs(_ dtos: [LegadoBookSourceDTO]) -> Int {
        var existingMap: [String: BookSource] = [:]
        existingMap.reserveCapacity(sources.count)
        for src in sources {
            existingMap["\(src.url)|\(src.name)"] = src
        }

        var count = 0
        for dto in dtos {
            guard let name = dto.bookSourceName, let url = dto.bookSourceUrl,
                  !name.isEmpty, !url.isEmpty else { continue }
            let key = "\(url)|\(name)"
            if let existing = existingMap[key] {
                existing.applyDTO(dto)
                count += 1
            } else {
                let src = BookSource(
                    name: name,
                    url: url,
                    group: (dto.bookSourceGroup?.isEmpty == false ? dto.bookSourceGroup! : "网络导入"),
                    isEnabled: dto.enabled ?? true,
                    searchPath: dto.searchUrl ?? "/search?q={key}"
                )
                src.applyDTO(dto)
                modelContext.insert(src)
                existingMap[key] = src
                count += 1
            }
        }
        return count
    }
}

struct BookSourceDetailView: View {
    @Bindable var source: BookSource
    @State private var testKeyword = "斗罗"
    @State private var isTesting = false
    @State private var testMessage: String?

    var body: some View {
        Form {
            Section("基本信息") {
                TextField("书源名称", text: $source.name)
                TextField("书源地址", text: $source.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("分组", text: $source.group)
                TextField("搜索路径 (searchUrl)", text: $source.searchPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle("启用此书源", isOn: $source.isEnabled)
            }

            Section("书源调试与测速") {
                TextField("测试关键词", text: $testKeyword)
                Button {
                    Task { await runTest() }
                } label: {
                    HStack {
                        Text("测试搜索解析")
                        Spacer()
                        if isTesting {
                            ProgressView()
                        } else if let testMessage {
                            Text(testMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isTesting || testKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Section("发现地址 (exploreUrl)") {
                TextEditor(text: $source.exploreUrl)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 70)
            }

            Section("Legado 解析规则 (JSON)") {
                ruleEditor("搜索规则 (ruleSearch)", text: $source.ruleSearchJSON)
                ruleEditor("详情规则 (ruleBookInfo)", text: $source.ruleBookInfoJSON)
                ruleEditor("目录规则 (ruleToc)", text: $source.ruleTocJSON)
                ruleEditor("正文规则 (ruleContent)", text: $source.ruleContentJSON)
            }
        }
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func ruleEditor(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.system(.caption2, design: .monospaced))
                .frame(minHeight: 64)
        }
    }

    private func runTest() async {
        isTesting = true
        let res = await LegadoSourceEngine.testSource(source.snapshot, keyword: testKeyword)
        source.lastCheckTime = .now
        if let err = res.error {
            testMessage = "失败 (\(res.latencyMs)ms): \(err)"
        } else {
            source.lastCheckLatencyMs = res.latencyMs
            testMessage = "成功 · \(res.count) 条结果 (\(res.latencyMs)ms)"
        }
        isTesting = false
    }
}
