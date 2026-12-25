import SwiftUI

struct TTSMiniPlayerBottomInsetModifier: ViewModifier {
    @State private var ttsManager = TTSPlaybackManager.shared

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if ttsManager.isActive {
                    Color.clear
                        .frame(height: 84)
                }
            }
    }
}

extension View {
    func ttsMiniPlayerBottomInset() -> some View {
        modifier(TTSMiniPlayerBottomInsetModifier())
    }
}

struct TTSPlayerOverlay: View {
    @Bindable var ttsManager: TTSPlaybackManager
    @Bindable var settings: ReaderSettings
    @State private var isExpanded = false
    @State private var showSleepTimerSheet = false
    @State private var showSettingsSheet = false

    private var statusLabel: String {
        if ttsManager.isUsingOfflineFallback {
            return "离线回退"
        }
        return (ttsManager.activePlaybackEngine ?? settings.ttsEngine).shortName
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                isExpanded = true
            } label: {
                HStack(spacing: 10) {
                    coverThumbnail(width: 34, height: 44, cornerRadius: 6)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(ttsManager.currentBookTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(subtitleText)
                            .font(.caption)
                            .foregroundStyle(ttsManager.isUsingOfflineFallback ? .orange : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                Button {
                    ttsManager.togglePlayPause()
                } label: {
                    Group {
                        if ttsManager.isLoading {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: ttsManager.isPlaying ? "pause.fill" : "play.fill")
                                .font(.body.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    ttsManager.nextChapter()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    ttsManager.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
        .padding(.horizontal, 16)
        .sheet(isPresented: $isExpanded) {
            expandedPlayerSheet
        }
    }

    @ViewBuilder
    private func coverThumbnail(width: CGFloat, height: CGFloat, cornerRadius: CGFloat) -> some View {
        if let cover = ttsManager.currentCoverImage {
            Image(uiImage: cover)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: width, height: height)
                .overlay {
                    Image(systemName: "headphones")
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                }
        }
    }

    private var subtitleText: String {
        if ttsManager.isUsingOfflineFallback {
            return chapterTitle.isEmpty ? "离线回退" : "离线回退 · \(chapterTitle)"
        }
        return chapterTitle.isEmpty ? "正在朗读" : chapterTitle
    }

    private var chapterTitle: String {
        if ttsManager.chapters.indices.contains(ttsManager.currentChapterIndex) {
            return ttsManager.chapters[ttsManager.currentChapterIndex].title
        }
        return ""
    }

    private var chapterProgressFraction: Double {
        let total = ttsManager.currentChapterParagraphCount
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(ttsManager.currentParagraphIndex + 1) / Double(total)))
    }

    private var expandedPlayerSheet: some View {
        VStack(spacing: 0) {
            // Top bar with dismiss button
            HStack {
                if ttsManager.isUsingOfflineFallback {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                        Text("离线回退")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                }

                Spacer()

                Button {
                    isExpanded = false
                } label: {
                    Image(systemName: "chevron.down.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 16)

            // Book header (frameless, clean Apple Music / Books style)
            HStack(spacing: 14) {
                coverThumbnail(width: 52, height: 70, cornerRadius: 8)
                    .shadow(color: .black.opacity(0.16), radius: 8, y: 4)

                VStack(alignment: .leading, spacing: 4) {
                    Text(ttsManager.currentBookTitle)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if !chapterTitle.isEmpty {
                        Text(chapterTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            Divider()
                .opacity(0.45)
                .padding(.horizontal, 24)

            // Frameless lyric-style live speaking area occupying remaining space
            ScrollViewReader { scrollProxy in
                ScrollView(showsIndicators: false) {
                    let paragraphs = ttsManager.currentChapterParagraphs
                    let currentIdx = ttsManager.currentParagraphIndex
                    if paragraphs.isEmpty {
                        Text("正在准备当前段落…")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 24)
                    } else {
                        let startIdx = max(0, currentIdx - 2)
                        let endIdx = min(paragraphs.count - 1, currentIdx + 10)
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(startIdx...endIdx, id: \.self) { idx in
                                let text = paragraphs[idx]
                                let isCurrent = (idx == currentIdx)
                                VStack(alignment: .leading, spacing: 6) {
                                    if isCurrent, let role = ttsManager.currentSpeakingRole {
                                        Text(role.displayName)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    }
                                    HStack(alignment: .top, spacing: 10) {
                                        if isCurrent {
                                            RoundedRectangle(cornerRadius: 2)
                                                .fill(Color.accentColor)
                                                .frame(width: 3)
                                                .padding(.vertical, 3)
                                        }
                                        Text(text)
                                            .font(isCurrent ? .title3.weight(.semibold) : .body)
                                            .foregroundStyle(
                                                isCurrent ? AnyShapeStyle(.primary) :
                                                (idx < currentIdx ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary.opacity(0.7)))
                                            )
                                            .lineSpacing(isCurrent ? 7 : 5)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .id(idx)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard idx != currentIdx else { return }
                                    ttsManager.jumpTo(chapterIndex: ttsManager.currentChapterIndex, paragraphIndex: idx)
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                    }
                }
                .onChange(of: ttsManager.currentParagraphIndex) { _, newIdx in
                    withAnimation(.easeInOut(duration: 0.3)) {
                        scrollProxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                }
            )

            // Bottom anchored transport & action dock
            VStack(spacing: 18) {
                // Chapter paragraph progress bar
                VStack(spacing: 6) {
                    ProgressView(value: chapterProgressFraction)
                        .tint(.primary)

                    HStack {
                        if ttsManager.currentChapterParagraphCount > 0 {
                            Text("第 \(ttsManager.currentParagraphIndex + 1) / \(ttsManager.currentChapterParagraphCount) 段")
                        } else {
                            Text("准备中")
                        }
                        Spacer()
                        Text("\(Int((chapterProgressFraction * 100).rounded()))%")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                // Transport buttons
                HStack(spacing: 48) {
                    Button {
                        ttsManager.previousChapter()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.title2)
                            .foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)

                    Button {
                        ttsManager.togglePlayPause()
                    } label: {
                        Group {
                            if ttsManager.isLoading {
                                ProgressView()
                                    .scaleEffect(1.3)
                                    .frame(width: 64, height: 64)
                            } else {
                                Image(systemName: ttsManager.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 64))
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        ttsManager.nextChapter()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.title2)
                            .foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                }

                // Minimalist footer toolbar (Apple Podcasts / Books style)
                HStack {
                    Menu {
                        ForEach([0.8, 1.0, 1.2, 1.5, 1.8, 2.0], id: \.self) { speed in
                            Button {
                                settings.ttsRate = speed
                                ttsManager.refreshRateSettings()
                            } label: {
                                HStack {
                                    Text("\(String(format: "%.1fx", speed))")
                                    if abs(settings.ttsRate - speed) < 0.05 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        footerActionItem(
                            icon: "gauge.with.dots.needle.33percent",
                            title: "\(String(format: "%.1fx", settings.ttsRate))",
                            isActive: abs(settings.ttsRate - 1.0) > 0.05
                        )
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        showSleepTimerSheet = true
                    } label: {
                        if let endDate = ttsManager.sleepTimerEndDate {
                            TimelineView(.periodic(from: .now, by: 1)) { _ in
                                let remaining = max(0, Int(endDate.timeIntervalSinceNow))
                                let label = String(format: "%02d:%02d", remaining / 60, remaining % 60)
                                footerActionItem(
                                    icon: "moon.zzz",
                                    title: label,
                                    isActive: true
                                )
                            }
                        } else {
                            footerActionItem(
                                icon: "moon.zzz",
                                title: sleepTimerShortLabel,
                                isActive: ttsManager.sleepTimerOption != .off
                            )
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        showSettingsSheet = true
                    } label: {
                        footerActionItem(
                            icon: "slider.horizontal.3",
                            title: "朗读设置",
                            isActive: false
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color(.systemBackground))
        .sheet(isPresented: $showSleepTimerSheet) {
            SleepTimerSheet(ttsManager: ttsManager)
        }
        .sheet(isPresented: $showSettingsSheet) {
            PlayerTTSSettingsSheet(ttsManager: ttsManager, settings: settings)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func footerActionItem(icon: String, title: String, isActive: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
            Text(title)
                .font(.caption2.weight(.medium))
        }
        .foregroundStyle(isActive ? Color.accentColor : .secondary)
        .frame(minWidth: 68, minHeight: 44)
        .contentShape(Rectangle())
    }

    private var sleepTimerShortLabel: String {
        if let endDate = ttsManager.sleepTimerEndDate {
            let remaining = max(0, Int(endDate.timeIntervalSinceNow))
            let mins = remaining / 60
            let secs = remaining % 60
            return String(format: "%02d:%02d", mins, secs)
        }
        switch ttsManager.sleepTimerOption {
        case .off: return "定时"
        case .endOfChapter: return "本章末"
        case .minutes(let m): return "\(m)分钟"
        }
    }
}

private struct PlayerTTSSettingsSheet: View {
    @Bindable var ttsManager: TTSPlaybackManager
    @Bindable var settings: ReaderSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("语音引擎") {
                    Picker("朗读引擎", selection: Binding(
                        get: { settings.ttsEngine },
                        set: { newEngine in
                            if newEngine == .edgeDirect || newEngine == .edgeServer {
                                settings.ttsVoiceName = EdgeTTSService.normalizeEdgeVoiceName(settings.ttsVoiceName)
                            }
                            ttsManager.switchEngine(newEngine)
                        }
                    )) {
                        ForEach(TTSEngine.allCases) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }

                    if ttsManager.isActive,
                       let active = ttsManager.activePlaybackEngine,
                       active != settings.ttsEngine {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Text("当前实际播放：\(active.shortName)（主引擎异常自动保底，恢复后自动切回）")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }

                    if settings.ttsEngine == .customHTTP && !CustomHTTPTTSStore.shared.engines.isEmpty {
                        Picker("HTTP 引擎", selection: Binding(
                            get: { settings.selectedCustomTTSEngineID },
                            set: { newID in
                                settings.selectedCustomTTSEngineID = newID
                                ttsManager.switchEngine(.customHTTP)
                            }
                        )) {
                            ForEach(CustomHTTPTTSStore.shared.engines) { item in
                                Text(item.name).tag(item.id)
                            }
                        }
                    }

                    if settings.ttsEngine == .edgeServer {
                        Picker("音频音质", selection: $settings.edgeTTSQuality) {
                            ForEach(EdgeTTSQuality.allCases) { quality in
                                Text(quality.displayName).tag(quality)
                            }
                        }
                    }
                }

                Section("朗读参数") {
                    HStack {
                        Text("语速 \(String(format: "%.1fx", settings.ttsRate))")
                        Slider(value: $settings.ttsRate, in: 0.5...2.0, step: 0.1)
                    }

                    if settings.ttsEngine == .edgeDirect || settings.ttsEngine == .edgeServer {
                        Picker("音色", selection: Binding(
                            get: {
                                let normalized = EdgeTTSService.normalizeEdgeVoiceName(settings.ttsVoiceName)
                                if EdgeTTSService.builtInEdgeVoices.contains(where: { $0.id == normalized }) {
                                    return normalized
                                }
                                return EdgeTTSService.builtInEdgeVoices.first?.id ?? "zh-CN-XiaoxiaoNeural"
                            },
                            set: { settings.ttsVoiceName = $0 }
                        )) {
                            ForEach(EdgeTTSService.builtInEdgeVoices) { voice in
                                Text(voice.friendlyName).tag(voice.id)
                            }
                        }
                    } else if settings.ttsEngine == .azure {
                        Picker("音色", selection: $settings.ttsVoiceName) {
                            ForEach(AzureVoiceOption.builtInChineseVoices) { voice in
                                Text(voice.displayName).tag(voice.shortName)
                            }
                        }

                        let styles = AzureVoiceOption.builtInChineseVoices
                            .first(where: { $0.shortName == settings.ttsVoiceName })?.styles ?? [""]
                        if styles.count > 1 {
                            Picker("情感风格", selection: $settings.ttsStyle) {
                                ForEach(styles, id: \.self) { style in
                                    Text(AzureVoiceOption.styleDisplayName(style)).tag(style)
                                }
                            }
                        }
                    }
                }
                Section {
                    Toggle("多角色对话朗读", isOn: $settings.ttsMultiRoleEnabled)
                        .onChange(of: settings.ttsMultiRoleEnabled) { _, _ in
                            ttsManager.refreshMultiRoleSettings()
                        }
                    if settings.ttsMultiRoleEnabled {
                        Picker("旁白音色", selection: $settings.ttsNarrationVoiceName) {
                            ForEach(EdgeTTSService.builtInEdgeVoices) { voice in
                                Text(voice.friendlyName).tag(voice.id)
                            }
                        }
                        .onChange(of: settings.ttsNarrationVoiceName) { _, _ in
                            ttsManager.refreshMultiRoleSettings()
                        }

                        Picker("男声音色", selection: $settings.ttsMaleVoiceName) {
                            ForEach(EdgeTTSService.builtInEdgeVoices.filter { $0.gender == "Male" }) { voice in
                                Text(voice.friendlyName).tag(voice.id)
                            }
                        }
                        .onChange(of: settings.ttsMaleVoiceName) { _, _ in
                            ttsManager.refreshMultiRoleSettings()
                        }

                        Picker("女声音色", selection: $settings.ttsFemaleVoiceName) {
                            ForEach(EdgeTTSService.builtInEdgeVoices.filter { $0.gender == "Female" }) { voice in
                                Text(voice.friendlyName).tag(voice.id)
                            }
                        }
                        .onChange(of: settings.ttsFemaleVoiceName) { _, _ in
                            ttsManager.refreshMultiRoleSettings()
                        }

                        Picker("其他角色音色", selection: $settings.ttsOtherVoiceName) {
                            ForEach(EdgeTTSService.builtInEdgeVoices) { voice in
                                Text(voice.friendlyName).tag(voice.id)
                            }
                        }
                        .onChange(of: settings.ttsOtherVoiceName) { _, _ in
                            ttsManager.refreshMultiRoleSettings()
                        }

                        Toggle("AI 精准角色识别", isOn: $settings.ttsAIMultiRoleEnabled)
                            .onChange(of: settings.ttsAIMultiRoleEnabled) { _, _ in
                                ttsManager.refreshMultiRoleSettings()
                            }
                    }
                } header: {
                    Text("多角色（旁白 / 男 / 女 / 其他）")
                }
            }
            .navigationTitle("朗读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct SleepTimerSheet: View {
    @Bindable var ttsManager: TTSPlaybackManager
    @Environment(\.dismiss) private var dismiss
    @State private var customMinutes: Int = 20

    private let options: [(option: SleepTimerOption, title: String, subtitle: String, icon: String)] = [
        (.off, "不开启", "持续朗读直到手动暂停", "infinity"),
        (.endOfChapter, "读完本章后暂停", "当前章节结束时自动停止", "book.pages"),
        (.minutes(15), "15 分钟", "适合小憩或睡前片刻", "clock"),
        (.minutes(30), "30 分钟", "最常用的睡前定时", "moon"),
        (.minutes(45), "45 分钟", "半小时以上的深度伴读", "moon.stars"),
        (.minutes(60), "60 分钟", "一小时后自动停止", "bed.double"),
        (.minutes(90), "90 分钟", "长时间伴读定时", "hourglass")
    ]

    var body: some View {
        NavigationStack {
            List {
                if ttsManager.sleepTimerOption != .off {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "timer")
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("定时运行中")
                                    .font(.subheadline.weight(.semibold))
                                Text(activeStatusText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("取消定时", role: .destructive) {
                                ttsManager.setSleepTimer(.off)
                                dismiss()
                            }
                            .font(.caption.weight(.medium))
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("选择定时方式") {
                    ForEach(options, id: \.option) { item in
                        let isSelected = ttsManager.sleepTimerOption == item.option
                        Button {
                            ttsManager.setSleepTimer(item.option)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon)
                                    .font(.body)
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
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
                    }
                }

                Section("自定义时间") {
                    Stepper("定时时长：\(customMinutes) 分钟", value: $customMinutes, in: 1...180, step: 5)
                    Button {
                        ttsManager.setSleepTimer(.minutes(customMinutes))
                        dismiss()
                    } label: {
                        HStack {
                            Label("按 \(customMinutes) 分钟开启定时", systemImage: "timer")
                            Spacer()
                            Image(systemName: "arrow.right.circle.fill")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("定时关闭")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var activeStatusText: String {
        if let endDate = ttsManager.sleepTimerEndDate {
            let remaining = max(0, Int(endDate.timeIntervalSinceNow))
            let mins = remaining / 60
            let secs = remaining % 60
            return String(format: "剩余 %02d:%02d 后自动暂停", mins, secs)
        }
        return "将在当前章节朗读完毕后自动暂停"
    }
}
