import SwiftData
import SwiftUI

struct SettingsView: View {
    @Query private var books: [Book]
    @Query private var sessions: [ReadingSession]
    @Query private var highlights: [ReadingHighlight]
    @Query private var sources: [BookSource]
    @Query private var replaceRules: [ReplaceRule]

    @State private var settings = ReaderSettings.shared
    @State private var cacheSizeBytes: Int64 = 0

    private var totalMinutes: Int {
        sessions.reduce(0) { $0 + $1.durationSeconds } / 60
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(LinearGradient(colors: [.orange, Color(red: 0.92, green: 0.28, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 52, height: 52)
                            Image(systemName: "book.closed.fill")
                                .font(.title2)
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Scrolla 读者")
                                .font(.headline)
                            Text("藏书 \(books.count) 本 · 累计 \(totalMinutes) 分钟 · 笔记 \(highlights.count) 条")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("阅读设置") {
                    NavigationLink {
                        ReaderSettingsSheet(settings: settings)
                    } label: {
                        Label("排版与阅读主题", systemImage: "textformat.size")
                    }

                    NavigationLink {
                        BookSourcesView()
                    } label: {
                        HStack {
                            Label("书源管理", systemImage: "globe")
                            Spacer()
                            Text("\(sources.filter(\.isEnabled).count) 个已启用")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        ReplaceRulesView()
                    } label: {
                        HStack {
                            Label("广告净化与替换规则", systemImage: "wand.and.stars")
                            Spacer()
                            Text("\(replaceRules.filter(\.isEnabled).count) 条规则")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("听书与语音") {
                    NavigationLink {
                        TTSEngineSettingsView(settings: settings)
                    } label: {
                        HStack {
                            Label("语音引擎与朗读参数", systemImage: "headphones")
                            Spacer()
                            let tts = TTSPlaybackManager.shared
                            let label = (tts.isActive ? (tts.activePlaybackEngine ?? settings.ttsEngine) : settings.ttsEngine).shortName
                            Text(label)
                                .font(.caption)
                                .foregroundStyle((tts.isActive && tts.activePlaybackEngine != nil && tts.activePlaybackEngine != settings.ttsEngine) ? .orange : .secondary)
                        }
                    }

                    NavigationLink {
                        MultiRoleSettingsView(settings: settings)
                    } label: {
                        HStack {
                            Label("多角色配音与 AI 剧本", systemImage: "person.2.wave.2")
                            Spacer()
                            Text(settings.ttsMultiRoleEnabled ? (settings.ttsAIMultiRoleEnabled ? "AI 已开启" : "已开启") : "未开启")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    NavigationLink {
                        AudioCacheSettingsView(settings: settings, cacheSizeBytes: $cacheSizeBytes)
                    } label: {
                        HStack {
                            Label("音频缓存管理", systemImage: "internaldrive")
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: cacheSizeBytes, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("数据与同步") {
                    NavigationLink {
                        WebDAVSettingsView()
                    } label: {
                        Label("WebDAV 云备份与同步", systemImage: "icloud.and.arrow.up")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
            .ttsMiniPlayerBottomInset()
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                cacheSizeBytes = await TTSCacheService.shared.currentCacheSizeBytes()
            }
        }
    }
}

private struct TTSEngineSettingsView: View {
    @Bindable var settings: ReaderSettings

    @AppStorage("tts.edgeServerURL") private var edgeServerURL = ""
    @State private var edgeAPIKey = KeychainService.loadEdgeTTSKey() ?? ""
    @State private var azureAPIKey = KeychainService.loadAzureKey() ?? ""
    @State private var isTestingAzure = false
    @State private var azureTestStatus: String?
    @State private var azureTestOK = false
    @State private var serverVoices: [EdgeTTSService.VoiceItem] = []
    @State private var isLoadingVoices = false
    @State private var isCheckingHealth = false
    @State private var healthStatusText: String?
    @State private var healthIsOK = false
    @State private var showAdvancedEdgeServer = false
    @State private var isTesting = false
    @State private var testStatus: String?

    private var edgeVoiceOptions: [EdgeTTSService.VoiceItem] {
        serverVoices.isEmpty ? EdgeTTSService.builtInEdgeVoices : serverVoices
    }

    var body: some View {
        Form {
            Section {
                Picker("默认语音引擎", selection: Binding(
                    get: { settings.ttsEngine },
                    set: { newEngine in
                        if newEngine == .edgeDirect || newEngine == .edgeServer {
                            settings.ttsVoiceName = EdgeTTSService.normalizeEdgeVoiceName(settings.ttsVoiceName)
                        }
                        TTSPlaybackManager.shared.switchEngine(newEngine)
                    }
                )) {
                    ForEach(TTSEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                if TTSPlaybackManager.shared.isActive,
                   let active = TTSPlaybackManager.shared.activePlaybackEngine,
                   active != settings.ttsEngine {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text("当前实际运行：\(active.shortName)（主引擎异常自动保底，恢复后自动切回）")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("语音引擎")
            } footer: {
                Text("默认使用微软 Edge TTS（内置免费），无需配置即可使用；网络异常时会自动回退到系统离线语音。")
            }

            if settings.ttsEngine == .edgeServer {
                Section {
                    let hasEdgeServer = !edgeServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    HStack {
                        Label(
                            hasEdgeServer ? "已配置自建服务" : "未配置服务地址",
                            systemImage: hasEdgeServer ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(hasEdgeServer ? .green : .orange)
                        Spacer()
                        if hasEdgeServer {
                            Text(edgeServerURL)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Picker("音频音质", selection: $settings.edgeTTSQuality) {
                        ForEach(EdgeTTSQuality.allCases) { quality in
                            Text(quality.displayName).tag(quality)
                        }
                    }

                    Button {
                        Task { await checkEdgeServerHealth() }
                    } label: {
                        HStack {
                            Label("服务健康检查", systemImage: "heart.text.square")
                            Spacer()
                            if isCheckingHealth {
                                ProgressView()
                            } else if let healthStatusText {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(healthIsOK ? Color.green : Color.red)
                                        .frame(width: 7, height: 7)
                                    Text(healthStatusText)
                                        .font(.caption)
                                        .foregroundStyle(healthIsOK ? .green : .red)
                                }
                            }
                        }
                    }
                    .disabled(isCheckingHealth)

                    Button {
                        Task { await loadEdgeServerVoices() }
                    } label: {
                        HStack {
                            Label("刷新服务端音色列表", systemImage: "arrow.clockwise")
                            Spacer()
                            if isLoadingVoices {
                                ProgressView()
                            } else if !serverVoices.isEmpty {
                                Text("已获取 \(serverVoices.count) 个")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(isLoadingVoices)

                    if edgeServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        TextField("服务地址（如 https://your-edge-tts.example.com）", text: $edgeServerURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("API Key（选填，存 Keychain）", text: $edgeAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: edgeAPIKey) { _, val in
                                KeychainService.saveEdgeTTSKey(val)
                            }
                    } else {
                        DisclosureGroup("修改服务地址（可选）", isExpanded: $showAdvancedEdgeServer) {
                            TextField("服务地址（如 https://your-edge-tts.example.com）", text: $edgeServerURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField("API Key（选填，存 Keychain）", text: $edgeAPIKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onChange(of: edgeAPIKey) { _, val in
                                    KeychainService.saveEdgeTTSKey(val)
                                }
                        }
                    }
                } header: {
                    Text("Edge TTS 自建服务")
                }
            } else if settings.ttsEngine == .customHTTP {
                Section {
                    NavigationLink {
                        CustomHTTPTTSSettingsView(settings: settings)
                    } label: {
                        HStack {
                            Label("自定义 HTTP TTS 引擎", systemImage: "network")
                            Spacer()
                            Text("\(CustomHTTPTTSStore.shared.engines.count) 个")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("自定义 HTTP TTS（兼容 Legado 格式）")
                } footer: {
                    Text("支持导入阅读（Legado）格式的 HTTP TTS JSON 配置，支持 {{speakText}}、{{speakSpeed}}、{{speakVoice}} 与 POST 请求。")
                }
            } else if settings.ttsEngine == .azure {
                Section {
                    TextField("服务区域（如 eastasia / eastus）", text: $settings.azureRegion)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Azure Speech Key（存 Keychain）", text: $azureAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: azureAPIKey) { _, val in
                            KeychainService.saveAzureKey(val)
                            settings.refreshAzureKeyStatus()
                        }
                    Button {
                        Task { await testAzureConnection() }
                    } label: {
                        HStack {
                            Label("测试 Azure 连接", systemImage: "checkmark.shield")
                            Spacer()
                            if isTestingAzure {
                                ProgressView()
                            } else if let azureTestStatus {
                                Text(azureTestStatus)
                                    .font(.caption)
                                    .foregroundStyle(azureTestOK ? .green : .red)
                            }
                        }
                    }
                    .disabled(isTestingAzure || azureAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Azure AI 语音配置")
                } footer: {
                    Text("请填写您自己的 Azure Speech 订阅密钥与区域，密钥将安全保存至系统 Keychain。")
                }
            }

            Section("朗读参数") {
                if settings.ttsEngine == .edgeDirect || settings.ttsEngine == .edgeServer {
                    Picker("默认音色", selection: Binding(
                        get: {
                            let normalized = EdgeTTSService.normalizeEdgeVoiceName(settings.ttsVoiceName)
                            if edgeVoiceOptions.contains(where: { $0.id == normalized }) {
                                return normalized
                            }
                            return edgeVoiceOptions.first?.id ?? "zh-CN-XiaoxiaoNeural"
                        },
                        set: { settings.ttsVoiceName = $0 }
                    )) {
                        ForEach(edgeVoiceOptions) { voice in
                            Text(voice.friendlyName).tag(voice.id)
                        }
                    }
                } else if settings.ttsEngine == .azure {
                    Picker("默认音色", selection: $settings.ttsVoiceName) {
                        ForEach(AzureVoiceOption.builtInChineseVoices) { voice in
                            Text(voice.displayName).tag(voice.shortName)
                        }
                    }
                }

                HStack {
                    Text("语速 \(String(format: "%.1fx", settings.ttsRate))")
                    Slider(value: $settings.ttsRate, in: 0.5...2.0, step: 0.1)
                }

                if settings.ttsEngine != .systemOffline && settings.ttsEngine != .customHTTP {
                    HStack {
                        Text("音调 \(Int(settings.ttsPitch))%")
                        Slider(value: $settings.ttsPitch, in: -25...25, step: 5)
                    }
                }

                if settings.ttsEngine == .azure {
                    let styles = AzureVoiceOption.builtInChineseVoices
                        .first(where: { $0.shortName == settings.ttsVoiceName })?.styles ?? [""]
                    Picker("情感风格", selection: $settings.ttsStyle) {
                        ForEach(styles, id: \.self) { style in
                            Text(AzureVoiceOption.styleDisplayName(style)).tag(style)
                        }
                    }
                }

                Button {
                    runSampleTest()
                } label: {
                    HStack {
                        Label("一键试听测试", systemImage: "play.circle")
                        Spacer()
                        if isTesting {
                            ProgressView()
                        } else if let testStatus {
                            Text(testStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isTesting)
            }
        }
        .ttsMiniPlayerBottomInset()
        .navigationTitle("语音引擎与朗读")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: settings.ttsEngine) {
            if settings.ttsEngine == .edgeServer,
               !edgeServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if healthStatusText == nil {
                    await checkEdgeServerHealth()
                }
                if serverVoices.isEmpty {
                    await loadEdgeServerVoices()
                }
            }
        }
    }

    private func checkEdgeServerHealth() async {
        isCheckingHealth = true
        defer { isCheckingHealth = false }
        do {
            let ms = try await EdgeTTSService.checkServerHealth(serverURL: edgeServerURL)
            healthIsOK = true
            healthStatusText = "在线 · \(ms)ms"
        } catch {
            healthIsOK = false
            healthStatusText = "不可用"
        }
    }

    private func loadEdgeServerVoices() async {
        isLoadingVoices = true
        defer { isLoadingVoices = false }
        if let fetched = try? await EdgeTTSService.fetchServerVoices(serverURL: edgeServerURL, apiKey: edgeAPIKey),
           !fetched.isEmpty {
            serverVoices = fetched
        }
    }

    private func runSampleTest() {
        isTesting = true
        testStatus = "正在播放试听…"
        TTSPlaybackManager.shared.playSamplePreview(text: "你好，我是 Scrolla 语音朗读助手，当前语速与音色测试正常。")
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isTesting = false
            testStatus = "测试已触发"
        }
    }

    private func testAzureConnection() async {
        isTestingAzure = true
        defer { isTestingAzure = false }
        do {
            let code = try await AzureTTSService.testConnection(apiKey: azureAPIKey, region: settings.azureRegion)
            azureTestOK = true
            azureTestStatus = "连接成功 (HTTP \(code))"
        } catch {
            azureTestOK = false
            azureTestStatus = error.localizedDescription
        }
    }
}

private struct MultiRoleSettingsView: View {
    @Bindable var settings: ReaderSettings

    @AppStorage("aiFilter.baseURL") private var aiBaseURL = "https://api.openai.com/v1"
    @AppStorage("aiFilter.model") private var aiModel = "gpt-4o-mini"
    @State private var aiAPIKey = KeychainService.loadAIFilterKey() ?? ""
    @State private var isTestingAI = false
    @State private var aiTestResult: (ok: Bool, message: String)?

    var body: some View {
        Form {
            Section {
                Toggle("开启多角色对话朗读", isOn: $settings.ttsMultiRoleEnabled)
                    .onChange(of: settings.ttsMultiRoleEnabled) { _, _ in
                        TTSPlaybackManager.shared.refreshMultiRoleSettings()
                    }
            } footer: {
                Text("开启后将自动区分旁白、男声、女声与其他角色，分别使用独立音色朗读。")
            }

            if settings.ttsMultiRoleEnabled {
                Section("角色音色配置") {
                    Picker("旁白音色", selection: $settings.ttsNarrationVoiceName) {
                        ForEach(EdgeTTSService.builtInEdgeVoices) { voice in
                            Text(voice.friendlyName).tag(voice.id)
                        }
                    }
                    .onChange(of: settings.ttsNarrationVoiceName) { _, _ in
                        TTSPlaybackManager.shared.refreshMultiRoleSettings()
                    }

                    Picker("男声音色", selection: $settings.ttsMaleVoiceName) {
                        ForEach(EdgeTTSService.builtInEdgeVoices.filter { $0.gender == "Male" }) { voice in
                            Text(voice.friendlyName).tag(voice.id)
                        }
                    }
                    .onChange(of: settings.ttsMaleVoiceName) { _, _ in
                        TTSPlaybackManager.shared.refreshMultiRoleSettings()
                    }

                    Picker("女声音色", selection: $settings.ttsFemaleVoiceName) {
                        ForEach(EdgeTTSService.builtInEdgeVoices.filter { $0.gender == "Female" }) { voice in
                            Text(voice.friendlyName).tag(voice.id)
                        }
                    }
                    .onChange(of: settings.ttsFemaleVoiceName) { _, _ in
                        TTSPlaybackManager.shared.refreshMultiRoleSettings()
                    }

                    Picker("其他角色音色", selection: $settings.ttsOtherVoiceName) {
                        ForEach(EdgeTTSService.builtInEdgeVoices) { voice in
                            Text(voice.friendlyName).tag(voice.id)
                        }
                    }
                    .onChange(of: settings.ttsOtherVoiceName) { _, _ in
                        TTSPlaybackManager.shared.refreshMultiRoleSettings()
                    }
                }

                Section {
                    Toggle("AI 精准角色识别", isOn: $settings.ttsAIMultiRoleEnabled)
                        .onChange(of: settings.ttsAIMultiRoleEnabled) { _, _ in
                            TTSPlaybackManager.shared.refreshMultiRoleSettings()
                        }

                    if settings.ttsAIMultiRoleEnabled {
                        TextField("API Base URL（如 https://api.deepseek.com/v1）", text: $aiBaseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("模型名称（如 deepseek-chat）", text: $aiModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("API Key（安全保存于 Keychain）", text: $aiAPIKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: aiAPIKey) { _, val in
                                KeychainService.saveAIFilterKey(val)
                            }
                        Button {
                            Task { await runAIConnectionTest() }
                        } label: {
                            HStack {
                                Label("测试 AI 连接", systemImage: "bolt.horizontal.circle")
                                Spacer()
                                if isTestingAI {
                                    ProgressView()
                                } else if let res = aiTestResult {
                                    Text(res.message)
                                        .font(.caption)
                                        .foregroundStyle(res.ok ? .green : .red)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .disabled(isTestingAI)
                    }
                } header: {
                    Text("AI 剧本解析（独立于广告过滤）")
                } footer: {
                    let hasAIKey = !(KeychainService.loadAIFilterKey()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    Text(hasAIKey
                        ? "已检测到 AI 密钥，开启后将按章后台结合上下文解析说话人与主角性别。"
                        : "填入 DeepSeek 等 OpenAI 兼容接口密钥后，可大幅提升无归属对话的识别准确率。")
                }
            }
        }
        .ttsMiniPlayerBottomInset()
        .navigationTitle("多角色配音")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runAIConnectionTest() async {
        isTestingAI = true
        defer { isTestingAI = false }
        do {
            let ms = try await ContentFilterService.testAIConnection(
                apiKey: aiAPIKey,
                baseURL: aiBaseURL,
                model: aiModel
            )
            aiTestResult = (true, "连接成功 · \(ms)ms")
        } catch {
            aiTestResult = (false, error.localizedDescription)
        }
    }
}

private struct AudioCacheSettingsView: View {
    @Bindable var settings: ReaderSettings
    @Binding var cacheSizeBytes: Int64

    @Query private var books: [Book]
    @AppStorage(TTSCacheService.cacheTTLDaysKey) private var cacheTTLDays = 7
    @State private var perBookCaches: [(bookId: UUID, bytes: Int64)] = []

    var body: some View {
        Form {
            Section("缓存概览与策略") {
                HStack {
                    Text("当前缓存占用")
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: cacheSizeBytes, countStyle: .file))
                        .foregroundStyle(.secondary)
                }

                Stepper("缓存上限: \(settings.ttsMaxCacheMB) MB", value: $settings.ttsMaxCacheMB, in: 100...2000, step: 100)

                Picker("自动过期清理", selection: $cacheTTLDays) {
                    Text("3 天").tag(3)
                    Text("7 天").tag(7)
                    Text("14 天").tag(14)
                    Text("30 天").tag(30)
                    Text("永不过期").tag(0)
                }
            }

            if !perBookCaches.isEmpty {
                Section("按书籍清理 (\(perBookCaches.count) 本)") {
                    ForEach(perBookCaches, id: \.bookId) { entry in
                        let title = books.first(where: { $0.id == entry.bookId })?.title ?? "已删除书籍"
                        HStack {
                            Text(title)
                                .lineLimit(1)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(role: .destructive) {
                                Task {
                                    await TTSCacheService.shared.clearCache(for: entry.bookId)
                                    await refreshCacheStats()
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            Section {
                Button("一键清理全部音频缓存", role: .destructive) {
                    Task {
                        await TTSCacheService.shared.clearAll()
                        await refreshCacheStats()
                    }
                }
            }
        }
        .ttsMiniPlayerBottomInset()
        .navigationTitle("音频缓存管理")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await TTSCacheService.shared.pruneExpiredAndEnforceLimit(maxCacheMB: settings.ttsMaxCacheMB)
            await refreshCacheStats()
        }
    }

    private func refreshCacheStats() async {
        cacheSizeBytes = await TTSCacheService.shared.currentCacheSizeBytes()
        perBookCaches = await TTSCacheService.shared.cacheSizesByBook()
    }
}

private struct CustomHTTPTTSSettingsView: View {
    @Bindable var settings: ReaderSettings
    @State private var store = CustomHTTPTTSStore.shared
    @State private var showImportSheet = false
    @State private var showEditorSheet = false
    @State private var editingEngine: CustomHTTPTTS?
    @State private var importJSONText = ""
    @State private var statusMessage: String?

    var body: some View {
        List {
            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    importJSONText = UIPasteboard.general.string ?? ""
                    showImportSheet = true
                } label: {
                    Label("导入 Legado HTTP TTS JSON", systemImage: "square.and.arrow.down")
                }

                Button {
                    editingEngine = CustomHTTPTTS(
                        name: "新建 HTTP 语音",
                        url: "https://example.com/tts?text={{speakText}}&speed={{speakSpeed}}"
                    )
                    showEditorSheet = true
                } label: {
                    Label("手动添加引擎", systemImage: "plus.circle")
                }
            }

            Section("已添加引擎") {
                if store.engines.isEmpty {
                    Text("暂无自定义 HTTP TTS 引擎，点击上方按钮导入或新建。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.engines) { engine in
                        let isSelected = settings.selectedCustomTTSEngineID == engine.id
                        HStack(spacing: 12) {
                            Button {
                                settings.selectedCustomTTSEngineID = engine.id
                                TTSPlaybackManager.shared.switchEngine(.customHTTP)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(engine.name)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        Text(engine.url)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                editingEngine = engine
                                showEditorSheet = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            store.delete(id: store.engines[idx].id)
                        }
                    }
                }
            }
        }
        .navigationTitle("自定义 HTTP TTS")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showImportSheet) {
            NavigationStack {
                Form {
                    Section {
                        TextEditor(text: $importJSONText)
                            .frame(minHeight: 200)
                            .font(.caption.monospaced())
                    } header: {
                        Text("粘贴 Legado HttpTTS JSON（支持单个对象或数组）")
                    }
                }
                .navigationTitle("导入 HTTP TTS")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showImportSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("导入") {
                            do {
                                let count = try store.importJSONData(Data(importJSONText.utf8))
                                statusMessage = "成功导入 \(count) 个 HTTP TTS 引擎"
                                showImportSheet = false
                            } catch {
                                statusMessage = error.localizedDescription
                            }
                        }
                        .disabled(importJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .sheet(isPresented: $showEditorSheet) {
            if let engine = editingEngine {
                CustomHTTPTTSEditorSheet(engine: engine) { saved in
                    store.saveEngine(saved)
                    if settings.selectedCustomTTSEngineID == 0 {
                        settings.selectedCustomTTSEngineID = saved.id
                    }
                }
            }
        }
    }
}

private struct CustomHTTPTTSEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var engine: CustomHTTPTTS
    let onSave: (CustomHTTPTTS) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("引擎名称", text: $engine.name)
                }

                Section {
                    TextEditor(text: $engine.url)
                        .frame(minHeight: 110)
                        .font(.caption.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("请求 URL 模板")
                } footer: {
                    Text("支持 {{speakText}}、{{speakSpeed}}、{{speakVoice}} 占位符，以及 Legado 格式的 ,{\"method\":\"POST\",\"body\":\"...\"} 后缀。")
                }

                Section("可选请求头（JSON 格式）") {
                    TextEditor(text: Binding(
                        get: { engine.header ?? "" },
                        set: { engine.header = $0.isEmpty ? nil : $0 }
                    ))
                    .frame(minHeight: 70)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
            }
            .navigationTitle("编辑 HTTP 引擎")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(engine)
                        dismiss()
                    }
                    .disabled(engine.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              engine.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct WebDAVSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("webdav.serverURL") private var serverURL = ""
    @AppStorage("webdav.username") private var username = ""
    @AppStorage("webdav.autoBackup") private var autoBackup = false
    @AppStorage("webdav.lastBackupAt") private var lastBackupTimestamp: Double = 0

    @State private var password = KeychainService.loadWebDAVPassword() ?? ""
    @State private var statusMessage: String?
    @State private var isBusy = false
    @State private var remoteBackups: [WebDAVBackupFile] = []
    @State private var isEditingConfig = false

    private var hasConfiguredServer: Bool {
        !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            Section {
                if isEditingConfig || !hasConfiguredServer {
                    TextField("服务器地址（如 https://dav.jianguoyun.com/dav/）", text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("用户名 / 邮箱", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("应用专用密码（存 Keychain）", text: $password)
                        .onChange(of: password) { _, val in
                            KeychainService.saveWebDAVPassword(val)
                        }
                    if hasConfiguredServer {
                        Button("完成配置") {
                            isEditingConfig = false
                        }
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(serverURL)
                                .font(.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(username.isEmpty ? "已配置（未填写用户名）" : "账号：\(username)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("修改配置") {
                            isEditingConfig = true
                        }
                        .font(.subheadline)
                    }
                }
                Toggle("退出阅读时自动云备份", isOn: $autoBackup)
            } header: {
                Text("WebDAV 服务器")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if lastBackupTimestamp > 0 {
                        let date = Date(timeIntervalSince1970: lastBackupTimestamp)
                        Text("上次备份：\(date.formatted(date: .abbreviated, time: .shortened))")
                    }
                    Text("备份内容包含：书籍阅读与听书进度、书签、高亮笔记、书源、广告净化规则、书单（不包含本地电子书原文件）。")
                }
            }

            Section("云同步操作") {
                Button {
                    Task { await verifyConnection() }
                } label: {
                    HStack {
                        Label("验证 WebDAV 连接", systemImage: "checkmark.shield")
                        Spacer()
                        if isBusy { ProgressView() }
                    }
                }
                .disabled(isBusy || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    Task { await backupNow() }
                } label: {
                    Label("立即备份到云端", systemImage: "icloud.and.arrow.up")
                }
                .disabled(isBusy || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    Task { await fetchBackups() }
                } label: {
                    Label("刷新云端备份列表", systemImage: "arrow.clockwise.icloud")
                }
                .disabled(isBusy || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !remoteBackups.isEmpty {
                Section("云端备份文件（点击恢复）") {
                    ForEach(remoteBackups) { file in
                        Button {
                            Task { await restore(file) }
                        } label: {
                            HStack {
                                Image(systemName: "doc.text")
                                    .foregroundStyle(.secondary)
                                Text(file.name)
                                    .font(.subheadline)
                                Spacer()
                                Text("恢复")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .disabled(isBusy)
                    }
                }
            }
        }
        .ttsMiniPlayerBottomInset()
        .navigationTitle("WebDAV 云同步")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func verifyConnection() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let code = try await WebDAVSyncService.testConnection(serverURL: serverURL, username: username, password: password)
            statusMessage = "连接成功 (HTTP \(code))"
            isEditingConfig = false
        } catch {
            statusMessage = "连接失败：\(error.localizedDescription)"
        }
    }

    private func backupNow() async {
        isBusy = true
        defer { isBusy = false }
        let payload = WebDAVSyncService.exportPayload(from: modelContext)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let snapshotName = "scrolla-backup-\(formatter.string(from: .now)).json"
        do {
            try await WebDAVSyncService.uploadBackup(payload, serverURL: serverURL, username: username, password: password, filename: "scrolla-backup-latest.json")
            try? await WebDAVSyncService.uploadBackup(payload, serverURL: serverURL, username: username, password: password, filename: snapshotName)
            lastBackupTimestamp = Date().timeIntervalSince1970
            statusMessage = "云备份成功：已上传 \(payload.books.count) 本书进度、\(payload.bookSources.count) 个书源、\(payload.replaceRules.count) 条净化规则。"
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func fetchBackups() async {
        isBusy = true
        defer { isBusy = false }
        do {
            remoteBackups = try await WebDAVSyncService.listBackups(serverURL: serverURL, username: username, password: password)
            statusMessage = remoteBackups.isEmpty ? "云端 Scrolla 目录暂无备份文件" : "找到 \(remoteBackups.count) 个云端备份"
        } catch {
            statusMessage = "获取列表失败：\(error.localizedDescription)"
        }
    }

    private func restore(_ file: WebDAVBackupFile) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let payload = try await WebDAVSyncService.downloadBackup(href: file.href, serverURL: serverURL, username: username, password: password)
            let res = WebDAVSyncService.restorePayload(payload, into: modelContext)
            statusMessage = "恢复完成：更新 \(res.booksUpdated) 本书进度，导入 \(res.sourcesAdded) 个书源，\(res.rulesAdded) 条规则。"
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}
