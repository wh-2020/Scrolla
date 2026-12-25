import AVFoundation
import Foundation
import MediaPlayer
import UIKit

enum SleepTimerOption: Equatable, Hashable, Sendable {
    case off
    case minutes(Int)
    case endOfChapter

    var displayName: String {
        switch self {
        case .off: "不开启"
        case .minutes(let m): "\(m) 分钟后"
        case .endOfChapter: "读完本章"
        }
    }
}

@Observable
@MainActor
final class TTSPlaybackManager: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = TTSPlaybackManager()

    var isPlaying = false
    var isLoading = false
    var isActive = false
    var isUsingOfflineFallback = false
    var fallbackPromptMessage: String?
    var currentSpeakingRole: DialogueRole?

    var currentBookId: UUID?
    var currentBookTitle: String = ""
    var currentAuthor: String = ""
    var currentCoverImage: UIImage?
    var chapters: [EPUBChapter] = []

    var currentChapterIndex: Int = 0
    var currentParagraphIndex: Int = 0
    var pausedAudioTime: TimeInterval = 0

    var currentChapterParagraphCount: Int {
        chapters[safe: currentChapterIndex]?.paragraphs.count ?? 0
    }

    var currentChapterParagraphs: [String] {
        chapters[safe: currentChapterIndex]?.paragraphs ?? []
    }

    var currentParagraphText: String {
        chapters[safe: currentChapterIndex]?.paragraphs[safe: currentParagraphIndex] ?? ""
    }

    var previousParagraphText: String? {
        guard currentParagraphIndex > 0 else { return nil }
        return chapters[safe: currentChapterIndex]?.paragraphs[safe: currentParagraphIndex - 1]
    }

    var nextParagraphText: String? {
        let nextIdx = currentParagraphIndex + 1
        return chapters[safe: currentChapterIndex]?.paragraphs[safe: nextIdx]
    }

    var sleepTimerOption: SleepTimerOption = .off
    var sleepTimerEndDate: Date?

    var onChapterOrParagraphChanged: ((Int, Int) -> Void)?
    var onProgressPersisted: ((Int, Int, TimeInterval) -> Void)?
    var onNeedLoadOnlineChapter: (@Sendable (Int) async -> [String]?)?
    var activeReplaceRules: [ContentFilterService.ReplaceRuleSnapshot] = []

    private var currentBookDirectory: URL?
    private var currentIsOnlineBook = false

    private var audioPlayer: AVAudioPlayer?
    private var preloadedPlayers: [String: AVAudioPlayer] = [:]
    private var preloadedPlayerOrder: [String] = []
    private let offlineQueue = DispatchQueue(label: "com.scrolla.tts.offline", qos: .userInitiated)
    private static let nowPlayingQueue = DispatchQueue(label: "com.scrolla.tts.nowplaying", qos: .utility)
    private nonisolated(unsafe) var offlineSynthesizer: AVSpeechSynthesizer?
    private nonisolated(unsafe) var activeUtteranceID: ObjectIdentifier?
    private var playbackGeneration: Int = 0
    private var playbackTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var spanTrackingTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var remoteCommandsConfigured = false
    private var audioSessionConfigured = false
    private var wasPlayingBeforeInterruption = false
    private var transitionBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var engineCooldownUntil: [TTSEngine: Date] = [:]
    var activePlaybackEngine: TTSEngine?
    private var consecutiveOnlineFailures: Int = 0
    private var isTempOfflineCurrentParagraph = false
    private struct ParagraphSpan {
        let paragraphIndex: Int
        let startRatio: Double
        let endRatio: Double
    }

    private struct PlaybackSegment {
        let role: DialogueRole
        let text: String
        let paragraphIndex: Int
        let spans: [ParagraphSpan]
    }

    private var currentSegments: [PlaybackSegment] = []
    private var currentSegmentIndex: Int = 0
    private var lastSpokenDialogueRole: DialogueRole?
    private var chapterScripts: [Int: [[DialogueSegment]]] = [:]
    private var scriptAnalysisTasks: [Int: Task<Void, Never>] = [:]
    private var cachedDurationPrefix: (chapterIndex: Int, count: Int, rate: Double, prefix: [TimeInterval])?
    private nonisolated(unsafe) static var cachedFallbackArtwork: (title: String, image: UIImage)?

    private override init() {
        super.init()
    }

    func startReading(
        book: Book,
        chapters: [EPUBChapter],
        chapterIndex: Int,
        paragraphIndex: Int,
        resumeFromTime: TimeInterval = 0,
        coverImage: UIImage? = nil
    ) {
        let clampedChapter = max(0, min(chapterIndex, max(0, chapters.count - 1)))
        let maxPara = max(0, (chapters[safe: clampedChapter]?.paragraphs.count ?? 1) - 1)
        let clampedPara = max(0, min(paragraphIndex, maxPara))

        // If already active at this exact book & position, avoid restarting from scratch
        if isActive,
           currentBookId == book.id,
           currentChapterIndex == clampedChapter,
           currentParagraphIndex == clampedPara {
            self.chapters = chapters
            if !isPlaying {
                resume()
            }
            return
        }

        self.currentBookId = book.id
        self.currentBookTitle = book.title
        self.currentAuthor = book.author
        self.currentCoverImage = coverImage
        self.currentBookDirectory = book.bookDirectoryURL
        self.currentIsOnlineBook = book.fileFormat.lowercased() == "online"
        self.chapters = chapters
        self.currentChapterIndex = clampedChapter
        self.currentParagraphIndex = clampedPara
        self.pausedAudioTime = resumeFromTime
        self.isActive = true
        self.isUsingOfflineFallback = false
        self.consecutiveOnlineFailures = 0
        self.isTempOfflineCurrentParagraph = false
        self.currentSegments = []
        self.currentSegmentIndex = 0
        self.chapterScripts.removeAll()
        self.fallbackPromptMessage = nil

        configureAudioSession()
        configureRemoteCommandsIfNeeded()
        playCurrentParagraph(seekTo: resumeFromTime, fastStart: resumeFromTime == 0)
    }

    func updateChapters(_ newChapters: [EPUBChapter]) {
        self.chapters = newChapters
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        endTransitionBackgroundTask()
        playbackTask?.cancel()
        spanTrackingTask?.cancel()
        cancelAllPrefetch()
        if let player = audioPlayer {
            pausedAudioTime = player.currentTime
            player.pause()
        }
        offlineQueue.async { [weak self] in
            guard let synth = self?.offlineSynthesizer, synth.isSpeaking else { return }
            synth.pauseSpeaking(at: .immediate)
        }
        isPlaying = false
        isLoading = false
        onProgressPersisted?(currentChapterIndex, currentParagraphIndex, pausedAudioTime)
        updateNowPlayingInfo()
    }

    func resume() {
        guard isActive else { return }
        configureAudioSession()
        if isUsingOfflineFallback || ReaderSettings.shared.ttsEngine == .systemOffline {
            offlineQueue.async { [weak self] in
                guard let self else { return }
                if let synth = self.offlineSynthesizer, synth.isPaused {
                    synth.continueSpeaking()
                    Task { @MainActor in
                        self.isPlaying = true
                        self.updateNowPlayingInfo()
                    }
                } else {
                    Task { @MainActor in
                        self.playCurrentParagraph(seekTo: self.pausedAudioTime, fastStart: self.pausedAudioTime == 0)
                    }
                }
            }
            return
        }
        if let player = audioPlayer, !player.isPlaying {
            startAudioPlayer(player, seekTo: pausedAudioTime > 0 ? pausedAudioTime : player.currentTime)
            updateNowPlayingInfo()
            return
        }
        playCurrentParagraph(seekTo: pausedAudioTime, fastStart: pausedAudioTime == 0)
    }

    func stop() {
        if isActive {
            let time = audioPlayer?.currentTime ?? pausedAudioTime
            onProgressPersisted?(currentChapterIndex, currentParagraphIndex, time)
        }
        endTransitionBackgroundTask()
        playbackTask?.cancel()
        spanTrackingTask?.cancel()
        cancelAllPrefetch()
        for task in scriptAnalysisTasks.values { task.cancel() }
        scriptAnalysisTasks.removeAll()
        chapterScripts.removeAll()
        currentSegments = []
        currentSegmentIndex = 0
        preloadedPlayers.removeAll()
        preloadedPlayerOrder.removeAll()
        sleepTimerTask?.cancel()
        audioPlayer?.stop()
        audioPlayer = nil
        pausedAudioTime = 0
        offlineQueue.async { [weak self] in
            guard let self, let synth = self.offlineSynthesizer else { return }
            self.activeUtteranceID = nil
            if synth.isSpeaking || synth.isPaused {
                synth.stopSpeaking(at: .immediate)
            }
        }
        isPlaying = false
        isLoading = false
        isActive = false
        sleepTimerOption = .off
        sleepTimerEndDate = nil
        audioSessionConfigured = false
        Self.nowPlayingQueue.async {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func nextChapter() {
        guard currentChapterIndex + 1 < chapters.count else {
            stop()
            return
        }
        currentChapterIndex += 1
        currentParagraphIndex = 0
        notifyProgress()
        playCurrentParagraph(fastStart: true)
    }

    func previousChapter() {
        guard currentChapterIndex > 0 else {
            currentParagraphIndex = 0
            notifyProgress()
            playCurrentParagraph(fastStart: true)
            return
        }
        currentChapterIndex -= 1
        currentParagraphIndex = 0
        notifyProgress()
        playCurrentParagraph(fastStart: true)
    }

    func jumpTo(chapterIndex: Int, paragraphIndex: Int) {
        guard chapters.indices.contains(chapterIndex) else { return }
        playbackGeneration += 1
        playbackTask?.cancel()
        preloadedPlayers.removeAll()
        preloadedPlayerOrder.removeAll()
        cancelAllPrefetch()
        currentChapterIndex = chapterIndex
        let count = chapters[chapterIndex].paragraphs.count
        currentParagraphIndex = max(0, min(paragraphIndex, max(0, count - 1)))
        notifyProgress()
        if isActive {
            playCurrentParagraph(fastStart: true)
        }
    }

    func playSamplePreview(text: String) {
        configureAudioSession()
        let settings = ReaderSettings.shared
        let engine = settings.ttsEngine
        if engine == .systemOffline {
            speakOffline(text: text)
            return
        }
        let rawEdgeServer = UserDefaults.standard.string(forKey: "tts.edgeServerURL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let edgeServer = engine == .edgeServer ? rawEdgeServer : ""
        let rawEdgeKey = KeychainService.loadEdgeTTSKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let edgeKey = engine == .edgeServer ? rawEdgeKey : ""
        let azureKey = engine == .azure ? (KeychainService.loadAzureKey() ?? "") : ""
        let customEngine = engine == .customHTTP ? CustomHTTPTTSStore.shared.currentEngine(id: settings.selectedCustomTTSEngineID) : nil
        let edgeQuality = settings.edgeTTSQuality
        Task {
            do {
                let data = try await Self.synthesizeParagraph(
                    engine: engine,
                    text: text,
                    voiceName: settings.ttsVoiceName,
                    rate: settings.ttsRate,
                    pitch: settings.ttsPitch,
                    style: settings.ttsStyle,
                    region: settings.azureRegion,
                    azureAPIKey: azureKey,
                    edgeServerURL: edgeServer,
                    edgeAPIKey: edgeKey,
                    edgeQuality: edgeQuality,
                    customEngine: customEngine
                )
                try playAudioData(data)
            } catch {
                speakOffline(text: text)
            }
        }
    }

    func switchEngine(_ engine: TTSEngine) {
        ReaderSettings.shared.ttsEngine = engine
        isUsingOfflineFallback = false
        consecutiveOnlineFailures = 0
        isTempOfflineCurrentParagraph = false
        fallbackPromptMessage = nil
        engineCooldownUntil.removeAll()
        activePlaybackEngine = engine
        preloadedPlayers.removeAll()
        preloadedPlayerOrder.removeAll()
        cancelAllPrefetch()
        if isActive {
            playCurrentParagraph(seekTo: 0, fastStart: true)
        }
    }

    func refreshMultiRoleSettings() {
        preloadedPlayers.removeAll()
        preloadedPlayerOrder.removeAll()
        cancelAllPrefetch()
        currentSegments = []
        currentSegmentIndex = 0
        if !ReaderSettings.shared.ttsMultiRoleEnabled {
            currentSpeakingRole = nil
        }
        if isActive && isPlaying {
            playCurrentParagraph(seekTo: 0, fastStart: true)
        }
    }

    func refreshRateSettings() {
        preloadedPlayers.removeAll()
        preloadedPlayerOrder.removeAll()
        cancelAllPrefetch()
        currentSegments = []
        currentSegmentIndex = 0
        if isActive && isPlaying {
            playCurrentParagraph(seekTo: 0, fastStart: true)
        }
    }

    func switchToOfflineFallback() {
        isUsingOfflineFallback = true
        fallbackPromptMessage = nil
        playCurrentParagraph()
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerOption = option
        switch option {
        case .off, .endOfChapter:
            sleepTimerEndDate = nil
        case .minutes(let mins):
            let totalSeconds = mins * 60
            sleepTimerEndDate = Date().addingTimeInterval(TimeInterval(totalSeconds))
            sleepTimerTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(totalSeconds))
                guard !Task.isCancelled else { return }
                self?.pause()
                self?.sleepTimerOption = .off
                self?.sleepTimerEndDate = nil
            }
        }
    }

    // MARK: - Core Playback & Prefetch

    private func playCurrentParagraph(seekTo startTime: TimeInterval = 0, fastStart: Bool = false) {
        playbackGeneration += 1
        let gen = playbackGeneration
        playbackTask?.cancel()
        spanTrackingTask?.cancel()
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil
        pausedAudioTime = startTime
        offlineQueue.async { [weak self] in
            guard let self, let synth = self.offlineSynthesizer else { return }
            self.activeUtteranceID = nil
            if synth.isSpeaking || synth.isPaused {
                synth.stopSpeaking(at: .immediate)
            }
        }

        if let ch = chapters[safe: currentChapterIndex], ch.paragraphs.isEmpty, currentIsOnlineBook {
            let targetCh = currentChapterIndex
            let bookDir = currentBookDirectory
            isLoading = true
            beginTransitionBackgroundTask()
            playbackTask = Task { [weak self] in
                guard let self else { return }
                var loaded: [String]?
                if let bookDir {
                    loaded = await Task.detached(priority: .userInitiated) {
                        OnlineBookCacheService.loadChapterParagraphs(chapterIndex: targetCh, from: bookDir)
                    }.value
                }
                if loaded == nil, let loader = self.onNeedLoadOnlineChapter {
                    loaded = await loader(targetCh)
                }
                await MainActor.run { [weak self] in
                    guard let self, self.isActive, self.currentChapterIndex == targetCh else { return }
                    self.isLoading = false
                    if let loaded, !loaded.isEmpty, self.chapters.indices.contains(targetCh) {
                        let filtered = ContentFilterService.applyRuleSnapshots(self.activeReplaceRules, bookTitle: self.currentBookTitle, to: loaded)
                        self.chapters[targetCh].paragraphs = filtered
                        self.playCurrentParagraph(seekTo: startTime, fastStart: fastStart)
                    } else if targetCh + 1 < self.chapters.count {
                        self.currentChapterIndex += 1
                        self.currentParagraphIndex = 0
                        self.playCurrentParagraph(seekTo: 0, fastStart: fastStart)
                    } else {
                        self.stop()
                    }
                }
            }
            return
        }

        // Prevent unbounded recursion on unloaded books with empty chapters
        var emptyGuard = 0
        while let ch = chapters[safe: currentChapterIndex], ch.paragraphs.isEmpty, emptyGuard < 3 {
            emptyGuard += 1
            if currentChapterIndex + 1 < chapters.count {
                currentChapterIndex += 1
                currentParagraphIndex = 0
            } else {
                stop()
                return
            }
        }

        guard let chapter = chapters[safe: currentChapterIndex], !chapter.paragraphs.isEmpty else {
            stop()
            return
        }

        // Skip purely decorative / punctuation-only paragraphs so cloud TTS won't return emptyAudio
        while let ch = chapters[safe: currentChapterIndex],
              currentParagraphIndex < ch.paragraphs.count,
              !ch.paragraphs[currentParagraphIndex].contains(where: { $0.isLetter || $0.isNumber }) {
            currentParagraphIndex += 1
        }

        guard let chAfterSkip = chapters[safe: currentChapterIndex] else {
            stop()
            return
        }
        if currentParagraphIndex >= chAfterSkip.paragraphs.count {
            advanceToNextParagraphOrChapter()
            return
        }

        isTempOfflineCurrentParagraph = false
        notifyProgress()
        updateNowPlayingInfo()

        let settings = ReaderSettings.shared
        let isOffline = isUsingOfflineFallback || settings.ttsEngine == .systemOffline
        let segments = buildBatchedSegments(
            chapterIndex: currentChapterIndex,
            startParagraph: currentParagraphIndex,
            includeChapterTitle: currentParagraphIndex == 0 && startTime == 0,
            allowCrossParagraphMerge: !isOffline,
            maxBatchChars: fastStart ? 65 : 240,
            maxBatchParagraphs: fastStart ? 2 : 8,
            settings: settings
        )
        currentSegments = segments
        currentSegmentIndex = 0
        if let lastRole = currentSegments.last(where: { $0.role != .narration })?.role {
            lastSpokenDialogueRole = lastRole
        }

        if settings.ttsMultiRoleEnabled && settings.ttsAIMultiRoleEnabled {
            scheduleAIScriptAnalysisIfNeeded(chapterIndex: currentChapterIndex)
        }

        playCurrentSegment(seekTo: startTime)
    }

    private func buildBatchedSegments(
        chapterIndex: Int,
        startParagraph: Int,
        includeChapterTitle: Bool,
        allowCrossParagraphMerge: Bool,
        maxBatchChars: Int = 240,
        maxBatchParagraphs: Int = 8,
        settings: ReaderSettings
    ) -> [PlaybackSegment] {
        guard let chapter = chapters[safe: chapterIndex], chapter.paragraphs.indices.contains(startParagraph) else {
            return []
        }

        if !allowCrossParagraphMerge {
            let rawText = chapter.paragraphs[startParagraph]
            var units = segmentsForParagraph(chapterIndex: chapterIndex, paragraphIndex: startParagraph, text: rawText, settings: settings)
            let chapterTitle = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if includeChapterTitle,
               !chapterTitle.isEmpty,
               chapterTitle.contains(where: { $0.isLetter || $0.isNumber }),
               rawText.trimmingCharacters(in: .whitespacesAndNewlines) != chapterTitle {
                units.insert(DialogueSegment(role: .narration, text: chapterTitle), at: 0)
            }
            return units.compactMap {
                let cleaned = Self.sanitizeTextForTTS($0.text)
                guard !cleaned.isEmpty else { return nil }
                return PlaybackSegment(
                    role: $0.role,
                    text: cleaned,
                    paragraphIndex: startParagraph,
                    spans: [ParagraphSpan(paragraphIndex: startParagraph, startRatio: 0, endRatio: 1)]
                )
            }
        }

        // 在线合成时，将连续相同音色的短段落合并为音频批次；首播使用小批次秒开，后续批次使用大合批降频
        var rawItems: [(paragraphIndex: Int, role: DialogueRole, text: String)] = []
        var totalChars = 0
        var scannedParagraphs = 0
        var idx = startParagraph

        while idx < chapter.paragraphs.count, scannedParagraphs < maxBatchParagraphs {
            let rawPara = chapter.paragraphs[idx]
            guard rawPara.contains(where: { $0.isLetter || $0.isNumber }) else {
                idx += 1
                continue
            }

            var paraUnits = segmentsForParagraph(chapterIndex: chapterIndex, paragraphIndex: idx, text: rawPara, settings: settings)
            if idx == startParagraph, includeChapterTitle {
                let chapterTitle = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !chapterTitle.isEmpty,
                   chapterTitle.contains(where: { $0.isLetter || $0.isNumber }),
                   rawPara.trimmingCharacters(in: .whitespacesAndNewlines) != chapterTitle {
                    paraUnits.insert(DialogueSegment(role: .narration, text: chapterTitle), at: 0)
                }
            }

            var sanitizedUnits: [DialogueSegment] = []
            for unit in paraUnits {
                let cleaned = Self.sanitizeTextForTTS(unit.text)
                guard !cleaned.isEmpty else { continue }
                for chunk in Self.splitLongTextForTTS(cleaned, maxLength: 400) {
                    sanitizedUnits.append(DialogueSegment(role: unit.role, text: chunk))
                }
            }
            guard !sanitizedUnits.isEmpty else {
                idx += 1
                continue
            }

            // 如果首段本身包含多个不同角色片段，保留首段完整片段序列并在最后一段与后续同角色合并；
            // 若后续段落会切换角色或超出字数上限，则在此处截断本批。
            let paraChars = sanitizedUnits.reduce(0) { $0 + $1.text.count }
            if !rawItems.isEmpty {
                let lastRole = rawItems.last?.role
                if sanitizedUnits.count != 1 || sanitizedUnits.first?.role != lastRole {
                    break
                }
                if totalChars + paraChars > maxBatchChars {
                    break
                }
            }

            for unit in sanitizedUnits {
                rawItems.append((idx, unit.role, unit.text))
            }
            totalChars += paraChars
            scannedParagraphs += 1
            if totalChars >= maxBatchChars {
                break
            }
            idx += 1
        }

        // 将相邻同角色的条目合并为一个 PlaybackSegment，并按字数比例记录各段落时间区间
        var result: [PlaybackSegment] = []
        var i = 0
        while i < rawItems.count {
            let role = rawItems[i].role
            var group: [(paragraphIndex: Int, text: String)] = [(rawItems[i].paragraphIndex, rawItems[i].text)]
            var j = i + 1
            while j < rawItems.count, rawItems[j].role == role {
                group.append((rawItems[j].paragraphIndex, rawItems[j].text))
                j += 1
            }

            let mergedText = group.map(\.text).joined(separator: "\n")
            let totalGroupChars = max(1, group.reduce(0) { $0 + max(1, $1.text.count) })
            var spans: [ParagraphSpan] = []
            var cursor = 0
            for item in group {
                let len = max(1, item.text.count)
                let startRatio = Double(cursor) / Double(totalGroupChars)
                cursor += len
                let endRatio = Double(cursor) / Double(totalGroupChars)
                if let last = spans.last, last.paragraphIndex == item.paragraphIndex {
                    spans[spans.count - 1] = ParagraphSpan(
                        paragraphIndex: item.paragraphIndex,
                        startRatio: last.startRatio,
                        endRatio: endRatio
                    )
                } else {
                    spans.append(ParagraphSpan(paragraphIndex: item.paragraphIndex, startRatio: startRatio, endRatio: endRatio))
                }
            }

            result.append(PlaybackSegment(
                role: role,
                text: mergedText,
                paragraphIndex: group[0].paragraphIndex,
                spans: spans
            ))
            i = j
        }
        return result
    }

    private func resolveVoice(for role: DialogueRole, settings: ReaderSettings) -> String {
        switch role {
        case .narration:
            return settings.ttsMultiRoleEnabled ? settings.ttsNarrationVoiceName : settings.ttsVoiceName
        case .male:
            return settings.ttsMaleVoiceName
        case .female:
            return settings.ttsFemaleVoiceName
        case .other:
            return settings.ttsOtherVoiceName
        }
    }

    private func segmentsForParagraph(
        chapterIndex: Int,
        paragraphIndex: Int,
        text: String,
        settings: ReaderSettings
    ) -> [DialogueSegment] {
        guard settings.ttsMultiRoleEnabled else {
            return [DialogueSegment(role: .narration, text: text)]
        }
        if let aiSegments = chapterScripts[chapterIndex]?[safe: paragraphIndex], !aiSegments.isEmpty {
            return aiSegments
        }
        var protagonistRole: DialogueRole?
        if let bookId = currentBookId {
            protagonistRole = DialogueScriptService.protagonistRole(for: bookId)
            if protagonistRole == nil, let ch = chapters[safe: chapterIndex],
               let inferred = DialogueScriptService.inferProtagonistRole(from: ch.paragraphs) {
                DialogueScriptService.saveProtagonistRole(inferred, for: bookId)
                protagonistRole = inferred
            }
        }
        let local = DialogueScriptService.parseLocally(
            paragraph: text,
            previousDialogueRole: lastSpokenDialogueRole,
            protagonistRole: protagonistRole
        )
        return local.isEmpty ? [DialogueSegment(role: .narration, text: text)] : local
    }

    private func scheduleAIScriptAnalysisIfNeeded(chapterIndex: Int) {
        guard let bookId = currentBookId,
              chapters.indices.contains(chapterIndex),
              chapterScripts[chapterIndex] == nil,
              scriptAnalysisTasks[chapterIndex] == nil else {
            return
        }
        let apiKey = KeychainService.loadAIFilterKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !apiKey.isEmpty else { return }

        let paragraphs = chapters[chapterIndex].paragraphs
        guard !paragraphs.isEmpty else { return }
        let baseURL = UserDefaults.standard.string(forKey: "aiFilter.baseURL") ?? "https://api.openai.com/v1"
        let model = UserDefaults.standard.string(forKey: "aiFilter.model") ?? "gpt-4o-mini"

        if let cached = DialogueScriptService.loadCachedChapterScript(bookId: bookId, chapterIndex: chapterIndex, paragraphs: paragraphs) {
            chapterScripts[chapterIndex] = cached
            return
        }

        scriptAnalysisTasks[chapterIndex] = Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.scriptAnalysisTasks.removeValue(forKey: chapterIndex)
                }
            }
            if let resolved = try? await DialogueScriptService.resolveChapterScriptWithAI(
                bookId: bookId,
                chapterIndex: chapterIndex,
                paragraphs: paragraphs,
                apiKey: apiKey,
                baseURL: baseURL,
                model: model
            ) {
                await MainActor.run { [weak self] in
                    self?.chapterScripts[chapterIndex] = resolved
                }
            }
        }
    }

    static func fallbackOrder(for primary: TTSEngine, hasEdgeServer: Bool, hasAzure: Bool) -> [TTSEngine] {
        switch primary {
        case .edgeDirect:
            var list: [TTSEngine] = [.edgeDirect]
            if hasEdgeServer { list.append(.edgeServer) }
            if hasAzure { list.append(.azure) }
            return list
        case .edgeServer:
            var list: [TTSEngine] = [.edgeServer]
            if hasAzure { list.append(.azure) }
            return list
        case .customHTTP:
            var list: [TTSEngine] = [.customHTTP]
            if hasEdgeServer { list.append(.edgeServer) }
            if hasAzure { list.append(.azure) }
            return list
        case .azure:
            return [.azure]
        case .systemOffline:
            return [.systemOffline]
        }
    }

    private func resolvedCredentials(settings: ReaderSettings) -> (
        edgeServer: String,
        edgeKey: String,
        azureKey: String,
        customEngine: CustomHTTPTTS?
    ) {
        let edgeServer = UserDefaults.standard.string(forKey: "tts.edgeServerURL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let edgeKey = KeychainService.loadEdgeTTSKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let azureKey = KeychainService.loadAzureKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let customEngine = CustomHTTPTTSStore.shared.currentEngine(id: settings.selectedCustomTTSEngineID)
        return (edgeServer, edgeKey, azureKey, customEngine)
    }

    private static func makeCacheKey(
        bookId: UUID,
        chapterIndex: Int,
        text: String,
        voice: String,
        rate: Double,
        style: String,
        engine: TTSEngine,
        edgeQuality: EdgeTTSQuality,
        customEngine: CustomHTTPTTS?
    ) -> String {
        let cacheStyleTag: String
        if engine == .customHTTP, let customEngine {
            cacheStyleTag = "\(engine.rawValue):\(customEngine.id):\(style)"
        } else if engine == .edgeServer {
            cacheStyleTag = "\(engine.rawValue):\(edgeQuality.rawValue):\(style)"
        } else {
            cacheStyleTag = "\(engine.rawValue):\(style)"
        }
        return TTSCacheService.cacheKey(
            bookId: bookId,
            chapterIndex: chapterIndex,
            paragraphText: text,
            voiceName: voice,
            rate: rate,
            style: cacheStyleTag
        )
    }

    private func playCurrentSegment(seekTo startTime: TimeInterval) {
        playbackGeneration += 1
        let gen = playbackGeneration
        playbackTask?.cancel()
        spanTrackingTask?.cancel()

        guard currentSegments.indices.contains(currentSegmentIndex) else {
            advanceToNextParagraphOrChapter()
            return
        }

        let segment = currentSegments[currentSegmentIndex]
        let batchEndParagraph = segment.spans.last?.paragraphIndex ?? segment.paragraphIndex
        let text = segment.text
        let settings = ReaderSettings.shared
        currentSpeakingRole = settings.ttsMultiRoleEnabled ? segment.role : nil
        let selectedEngine = settings.ttsEngine

        if isUsingOfflineFallback || selectedEngine == .systemOffline {
            activePlaybackEngine = .systemOffline
            speakOffline(text: text, role: segment.role)
            return
        }

        guard let bookId = currentBookId else { return }
        let voice = resolveVoice(for: segment.role, settings: settings)
        let rate = settings.ttsRate
        let pitch = settings.ttsPitch
        let style = settings.ttsStyle
        let region = settings.azureRegion
        let maxCacheMB = settings.ttsMaxCacheMB
        let chapterIdx = currentChapterIndex
        let creds = resolvedCredentials(settings: settings)
        let edgeQuality = settings.edgeTTSQuality

        let now = Date()
        let fullOrder = Self.fallbackOrder(
            for: selectedEngine,
            hasEdgeServer: !creds.edgeServer.isEmpty,
            hasAzure: !creds.azureKey.isEmpty
        )
        let activeCandidates = fullOrder.filter { eng in
            (engineCooldownUntil[eng] ?? .distantPast) <= now
        }

        guard !activeCandidates.isEmpty else {
            isUsingOfflineFallback = true
            activePlaybackEngine = .systemOffline
            speakOffline(text: text, role: segment.role)
            return
        }

        // Zero-latency seamless playback if first available candidate's AVAudioPlayer was already pre-decoded
        if startTime == 0 {
            for candidate in activeCandidates {
                let key = Self.makeCacheKey(
                    bookId: bookId,
                    chapterIndex: chapterIdx,
                    text: text,
                    voice: voice,
                    rate: rate,
                    style: style,
                    engine: candidate,
                    edgeQuality: edgeQuality,
                    customEngine: creds.customEngine
                )
                if let readyPlayer = preloadedPlayers.removeValue(forKey: key) {
                    preloadedPlayerOrder.removeAll { $0 == key }
                    self.consecutiveOnlineFailures = 0
                    self.isUsingOfflineFallback = false
                    self.activePlaybackEngine = candidate
                    self.isLoading = false
                    self.pausedAudioTime = 0
                    self.startAudioPlayer(readyPlayer, seekTo: 0)
                    if currentSegmentIndex == 0 {
                        updateNowPlayingInfo()
                    }
                    self.prefetchUpcoming(from: chapterIdx, paragraphIndex: batchEndParagraph)
                    return
                }
            }
        }

        // Delay showing spinner by 120ms so local disk cache hits never flicker UI
        let loadingTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled, self.playbackGeneration == gen else { return }
            self.isLoading = true
        }
        isPlaying = true
        beginTransitionBackgroundTask()

        playbackTask = Task { [weak self] in
            guard let self else { return }
            defer { loadingTask.cancel() }

            var playedSuccessfully = false
            for candidate in activeCandidates {
                guard !Task.isCancelled, self.playbackGeneration == gen else { return }
                let cacheKey = Self.makeCacheKey(
                    bookId: bookId,
                    chapterIndex: chapterIdx,
                    text: text,
                    voice: voice,
                    rate: rate,
                    style: style,
                    engine: candidate,
                    edgeQuality: edgeQuality,
                    customEngine: creds.customEngine
                )
                do {
                    let audioData: Data
                    if let cached = await TTSCacheService.shared.cachedAudio(forKey: cacheKey, bookId: bookId) {
                        audioData = cached
                    } else {
                        audioData = try await Self.synthesizeWithRetry(
                            engine: candidate,
                            text: text,
                            voiceName: voice,
                            rate: rate,
                            pitch: pitch,
                            style: style,
                            region: region,
                            azureAPIKey: creds.azureKey,
                            edgeServerURL: creds.edgeServer,
                            edgeAPIKey: creds.edgeKey,
                            edgeQuality: edgeQuality,
                            customEngine: creds.customEngine
                        )
                        await TTSCacheService.shared.storeAudio(audioData, forKey: cacheKey, maxCacheMB: maxCacheMB, bookId: bookId)
                    }

                    guard !Task.isCancelled, self.playbackGeneration == gen else { return }
                    loadingTask.cancel()
                    self.engineCooldownUntil.removeValue(forKey: candidate)
                    self.consecutiveOnlineFailures = 0
                    self.isUsingOfflineFallback = false
                    self.activePlaybackEngine = candidate
                    try await self.playAudioDataAsync(audioData, seekTo: startTime, generation: gen)
                    guard !Task.isCancelled, self.playbackGeneration == gen else { return }
                    self.isLoading = false
                    self.pausedAudioTime = 0
                    self.prefetchUpcoming(from: chapterIdx, paragraphIndex: batchEndParagraph)
                    playedSuccessfully = true
                    break
                } catch {
                    guard !Task.isCancelled, self.playbackGeneration == gen else { return }
                    let cooldown: TimeInterval = (candidate == .edgeDirect) ? 180 : 60
                    self.engineCooldownUntil[candidate] = Date().addingTimeInterval(cooldown)
                    continue
                }
            }

            if !playedSuccessfully, !Task.isCancelled, self.playbackGeneration == gen {
                loadingTask.cancel()
                self.isLoading = false
                self.consecutiveOnlineFailures += 1
                self.isUsingOfflineFallback = true
                self.activePlaybackEngine = .systemOffline
                self.speakOffline(text: text, role: segment.role)
            }
        }
    }

    nonisolated private static func synthesizeWithRetry(
        engine: TTSEngine,
        text: String,
        voiceName: String,
        rate: Double,
        pitch: Double,
        style: String,
        region: String,
        azureAPIKey: String,
        edgeServerURL: String,
        edgeAPIKey: String,
        edgeQuality: EdgeTTSQuality,
        customEngine: CustomHTTPTTS?
    ) async throws -> Data {
        do {
            return try await synthesizeParagraph(
                engine: engine,
                text: text,
                voiceName: voiceName,
                rate: rate,
                pitch: pitch,
                style: style,
                region: region,
                azureAPIKey: azureAPIKey,
                edgeServerURL: edgeServerURL,
                edgeAPIKey: edgeAPIKey,
                edgeQuality: edgeQuality,
                customEngine: customEngine
            )
        } catch {
            if let urlErr = error as? URLError {
                switch urlErr.code {
                case .notConnectedToInternet, .cannotConnectToHost:
                    throw error
                case .timedOut, .networkConnectionLost:
                    try await Task.sleep(for: .milliseconds(250))
                default:
                    try await Task.sleep(for: .milliseconds(200))
                }
            } else if let azErr = error as? AzureTTSError {
                switch azErr {
                case .missingCredentials, .unauthorized:
                    throw error
                case .quotaOrRateLimited:
                    try await Task.sleep(for: .milliseconds(800))
                default:
                    try await Task.sleep(for: .milliseconds(300))
                }
            } else if let edgeErr = error as? EdgeTTSError {
                switch edgeErr {
                case .invalidURL:
                    throw error
                case .httpError(let code) where code == 429 || code == 502 || code == 503 || code == 504:
                    try await Task.sleep(for: .milliseconds(1200))
                default:
                    try await Task.sleep(for: .milliseconds(350))
                }
            } else if engine == .edgeDirect {
                throw error
            } else {
                try await Task.sleep(for: .milliseconds(300))
            }
            return try await synthesizeParagraph(
                engine: engine,
                text: text,
                voiceName: voiceName,
                rate: rate,
                pitch: pitch,
                style: style,
                region: region,
                azureAPIKey: azureAPIKey,
                edgeServerURL: edgeServerURL,
                edgeAPIKey: edgeAPIKey,
                edgeQuality: edgeQuality,
                customEngine: customEngine
            )
        }
    }

    nonisolated private static func synthesizeParagraph(
        engine: TTSEngine,
        text: String,
        voiceName: String,
        rate: Double,
        pitch: Double,
        style: String,
        region: String,
        azureAPIKey: String,
        edgeServerURL: String,
        edgeAPIKey: String,
        edgeQuality: EdgeTTSQuality,
        customEngine: CustomHTTPTTS?
    ) async throws -> Data {
        switch engine {
        case .edgeServer:
            let trimmedEdge = edgeServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedEdge.isEmpty else {
                throw EdgeTTSError.invalidURL
            }
            return try await EdgeTTSService.synthesizeViaServer(
                text: text,
                voiceName: voiceName,
                rate: rate,
                pitch: pitch,
                quality: edgeQuality,
                serverURL: trimmedEdge,
                apiKey: edgeAPIKey
            )
        case .customHTTP:
            guard let customEngine else {
                throw CustomHTTPTTSError.noEngineSelected
            }
            return try await CustomHTTPTTSService.synthesize(
                engine: customEngine,
                text: text,
                rate: rate,
                voiceName: voiceName
            )
        case .azure:
            let trimmedAzure = azureAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedAzure.isEmpty else {
                throw AzureTTSError.missingCredentials
            }
            return try await AzureTTSService.synthesize(
                text: text,
                voiceName: voiceName,
                rate: rate,
                pitch: pitch,
                style: style,
                apiKey: trimmedAzure,
                region: region
            )
        case .edgeDirect:
            return try await EdgeTTSService.synthesizeDirect(
                text: text,
                voiceName: voiceName,
                rate: rate,
                pitch: pitch
            )
        case .systemOffline:
            throw EdgeTTSError.emptyAudio
        }
    }

    private func playAudioData(_ data: Data, seekTo startTime: TimeInterval = 0) throws {
        let player = try AVAudioPlayer(data: data)
        player.prepareToPlay()
        startAudioPlayer(player, seekTo: startTime)
        updateNowPlayingInfo()
    }

    private func playAudioDataAsync(_ data: Data, seekTo startTime: TimeInterval, generation: Int) async throws {
        let player: AVAudioPlayer = try await withCheckedThrowingContinuation { continuation in
            Self.nowPlayingQueue.async {
                do {
                    let p = try AVAudioPlayer(data: data)
                    p.prepareToPlay()
                    if startTime > 0 && startTime < p.duration {
                        p.currentTime = startTime
                    }
                    continuation.resume(returning: p)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        guard self.playbackGeneration == generation else { return }
        startAudioPlayer(player, seekTo: startTime)
        updateNowPlayingInfo()
    }

    private func startAudioPlayer(_ player: AVAudioPlayer, seekTo startTime: TimeInterval = 0) {
        player.delegate = self
        if startTime > 0 && startTime < player.duration {
            player.currentTime = startTime
        }
        self.audioPlayer = player
        self.isPlaying = true
        self.isLoading = false
        endTransitionBackgroundTask()
        startSpanTrackingIfNeeded(for: player)

        if player.play() {
            return
        }

        // 若后台/中断恢复瞬间音频会话被系统挂起导致 play() 返回 false，重新激活会话并重试
        let gen = playbackGeneration
        Task { @MainActor [weak self] in
            guard let self, self.isActive, self.isPlaying, self.playbackGeneration == gen, self.audioPlayer === player else { return }
            await Task.detached(priority: .userInitiated) {
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .spokenAudio, options: [])
                try? session.setActive(true)
            }.value
            try? await Task.sleep(for: .milliseconds(120))
            guard self.isActive, self.isPlaying, self.playbackGeneration == gen, self.audioPlayer === player else { return }
            if !player.play() {
                self.playCurrentParagraph(seekTo: player.currentTime)
            }
        }
    }

    private func beginTransitionBackgroundTask() {
        guard transitionBackgroundTaskID == .invalid else { return }
        transitionBackgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "ScrollaTTSTransition") { [weak self] in
            Task { @MainActor [weak self] in
                self?.endTransitionBackgroundTask()
            }
        }
    }

    private func endTransitionBackgroundTask() {
        guard transitionBackgroundTaskID != .invalid else { return }
        let id = transitionBackgroundTaskID
        transitionBackgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private func startSpanTrackingIfNeeded(for player: AVAudioPlayer) {
        spanTrackingTask?.cancel()
        guard let segment = currentSegments[safe: currentSegmentIndex], segment.spans.count > 1 else {
            return
        }
        let spans = segment.spans
        let gen = playbackGeneration
        let playerID = ObjectIdentifier(player)
        spanTrackingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled,
                      let self,
                      self.isPlaying,
                      self.playbackGeneration == gen,
                      let active = self.audioPlayer,
                      ObjectIdentifier(active) == playerID else {
                    return
                }
                let duration = active.duration
                guard duration > 0.1 else { continue }
                let ratio = min(max(active.currentTime / duration, 0), 1)
                if let matched = spans.first(where: { ratio >= $0.startRatio && ratio <= $0.endRatio }) ?? spans.last,
                   matched.paragraphIndex != self.currentParagraphIndex {
                    self.currentParagraphIndex = matched.paragraphIndex
                    self.notifyProgress()
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    private func speakOffline(text: String, role: DialogueRole = .narration) {
        let cleanedText = Self.sanitizeTextForTTS(text)
        guard !cleanedText.isEmpty else {
            advanceToNextParagraphOrChapter()
            return
        }
        let rateScale = ReaderSettings.shared.ttsRate
        let pitchMultiplier: Float
        switch role {
        case .narration: pitchMultiplier = 1.0
        case .male: pitchMultiplier = 0.86
        case .female: pitchMultiplier = 1.14
        case .other: pitchMultiplier = 0.78
        }
        isLoading = false
        isPlaying = true
        updateNowPlayingInfo()

        offlineQueue.async { [weak self] in
            guard let self else { return }
            let synth: AVSpeechSynthesizer
            if let existing = self.offlineSynthesizer {
                synth = existing
            } else {
                let created = AVSpeechSynthesizer()
                created.delegate = self
                self.offlineSynthesizer = created
                synth = created
            }
            if synth.isSpeaking || synth.isPaused {
                synth.stopSpeaking(at: .immediate)
            }
            let utterance = AVSpeechUtterance(string: cleanedText)
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
            let normalizedRate = Float(0.5 * rateScale)
            utterance.rate = min(max(normalizedRate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
            utterance.pitchMultiplier = pitchMultiplier
            self.activeUtteranceID = ObjectIdentifier(utterance)
            synth.speak(utterance)
        }
    }

    private func prefetchUpcoming(from chapterIndex: Int, paragraphIndex: Int) {
        let settings = ReaderSettings.shared
        let primaryEngine = settings.ttsEngine
        guard primaryEngine != .systemOffline,
              let bookId = currentBookId,
              let chapter = chapters[safe: chapterIndex] else {
            return
        }

        let creds = resolvedCredentials(settings: settings)
        let now = Date()
        let fullOrder = Self.fallbackOrder(
            for: primaryEngine,
            hasEdgeServer: !creds.edgeServer.isEmpty,
            hasAzure: !creds.azureKey.isEmpty
        )
        guard let engine = fullOrder.first(where: { (engineCooldownUntil[$0] ?? .distantPast) <= now }) else {
            return
        }

        let rate = settings.ttsRate
        let pitch = settings.ttsPitch
        let style = settings.ttsStyle
        let region = settings.azureRegion
        let maxCacheMB = settings.ttsMaxCacheMB
        let edgeServer = creds.edgeServer
        let edgeKey = creds.edgeKey
        let azureKey = creds.azureKey
        let customEngine = creds.customEngine
        let edgeQuality = settings.edgeTTSQuality

        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let maxBatches = lowPower ? 2 : 3
        let maxPredecodeCount = lowPower ? 1 : 2
        var upcomingSegments: [(chapterIndex: Int, text: String, voice: String)] = []

        if currentSegmentIndex + 1 < currentSegments.count {
            for seg in currentSegments[(currentSegmentIndex + 1)...].prefix(maxBatches) {
                upcomingSegments.append((chapterIndex, seg.text, resolveVoice(for: seg.role, settings: settings)))
            }
        }

        // 构建后续合批语音段（每批约 240 字，大幅减少请求频次，同时覆盖 10~20+ 个自然段）
        var cursorPara = paragraphIndex + 1
        while upcomingSegments.count < maxBatches, cursorPara < chapter.paragraphs.count {
            let batched = buildBatchedSegments(
                chapterIndex: chapterIndex,
                startParagraph: cursorPara,
                includeChapterTitle: false,
                allowCrossParagraphMerge: true,
                settings: settings
            )
            guard !batched.isEmpty else {
                cursorPara += 1
                continue
            }
            for seg in batched {
                if upcomingSegments.count >= maxBatches { break }
                upcomingSegments.append((chapterIndex, seg.text, resolveVoice(for: seg.role, settings: settings)))
            }
            let lastCovered = batched.last?.spans.last?.paragraphIndex ?? cursorPara
            cursorPara = lastCovered + 1
        }

        // Cross-chapter prefetch when nearing end of current chapter
        if upcomingSegments.count < maxBatches, chapters.indices.contains(chapterIndex + 1) {
            let nextChIdx = chapterIndex + 1
            if chapters[nextChIdx].paragraphs.isEmpty && currentIsOnlineBook {
                let bookDir = currentBookDirectory
                let loader = onNeedLoadOnlineChapter
                Task(priority: .medium) { [weak self] in
                    var loaded: [String]?
                    if let bookDir {
                        loaded = await Task.detached(priority: .medium) {
                            OnlineBookCacheService.loadChapterParagraphs(chapterIndex: nextChIdx, from: bookDir)
                        }.value
                    }
                    if loaded == nil, let loader {
                        loaded = await loader(nextChIdx)
                    }
                    if let loaded, !loaded.isEmpty, let self, self.chapters.indices.contains(nextChIdx) {
                        if self.chapters[nextChIdx].paragraphs.isEmpty {
                            let filtered = ContentFilterService.applyRuleSnapshots(self.activeReplaceRules, bookTitle: self.currentBookTitle, to: loaded)
                            self.chapters[nextChIdx].paragraphs = filtered
                            self.prefetchUpcoming(from: chapterIndex, paragraphIndex: paragraphIndex)
                        }
                    }
                }
            } else if !chapters[nextChIdx].paragraphs.isEmpty {
                let nextCh = chapters[nextChIdx]
                var nextCursor = 0
                while nextCursor < nextCh.paragraphs.count,
                      !nextCh.paragraphs[nextCursor].contains(where: { $0.isLetter || $0.isNumber }) {
                    nextCursor += 1
                }
                if nextCursor < nextCh.paragraphs.count {
                    let batched = buildBatchedSegments(
                        chapterIndex: nextChIdx,
                        startParagraph: nextCursor,
                        includeChapterTitle: nextCursor == 0,
                        allowCrossParagraphMerge: true,
                        settings: settings
                    )
                    for seg in batched {
                        if upcomingSegments.count >= maxBatches { break }
                        upcomingSegments.append((nextChIdx, seg.text, resolveVoice(for: seg.role, settings: settings)))
                    }
                }
            }
        }

        let targets: [(text: String, voice: String, key: String)] = upcomingSegments.map { item in
            let key = Self.makeCacheKey(
                bookId: bookId,
                chapterIndex: item.chapterIndex,
                text: item.text,
                voice: item.voice,
                rate: rate,
                style: style,
                engine: engine,
                edgeQuality: edgeQuality,
                customEngine: customEngine
            )
            return (item.text, item.voice, key)
        }

        let pendingTargets = targets.filter { preloadedPlayers[$0.key] == nil }
        guard !pendingTargets.isEmpty else { return }

        // 串行单任务预加载，避免并发打满自建 TTS / 触发限流 429
        prefetchTask?.cancel()
        prefetchTask = Task.detached(priority: .medium) { [weak self] in
            for (offset, target) in pendingTargets.enumerated() {
                if Task.isCancelled { return }
                let audioData: Data?
                if let cached = await TTSCacheService.shared.cachedAudio(forKey: target.key, bookId: bookId) {
                    audioData = cached
                } else if let fetched = try? await Self.synthesizeParagraph(
                    engine: engine,
                    text: target.text,
                    voiceName: target.voice,
                    rate: rate,
                    pitch: pitch,
                    style: style,
                    region: region,
                    azureAPIKey: azureKey,
                    edgeServerURL: edgeServer,
                    edgeAPIKey: edgeKey,
                    edgeQuality: edgeQuality,
                    customEngine: customEngine
                ) {
                    await TTSCacheService.shared.storeAudio(fetched, forKey: target.key, maxCacheMB: maxCacheMB, bookId: bookId)
                    audioData = fetched
                    if engine == .edgeServer {
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                } else {
                    audioData = nil
                }

                // Pre-decode and prepare AVAudioPlayer for up to maxPredecodeCount segments so transitions are 0ms gapless
                if offset < maxPredecodeCount, let data = audioData, !Task.isCancelled {
                    if let prepared = try? AVAudioPlayer(data: data) {
                        prepared.prepareToPlay()
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            if self.preloadedPlayers[target.key] == nil {
                                if self.preloadedPlayerOrder.count >= 6, let oldest = self.preloadedPlayerOrder.first {
                                    self.preloadedPlayerOrder.removeFirst()
                                    self.preloadedPlayers.removeValue(forKey: oldest)
                                }
                                self.preloadedPlayerOrder.append(target.key)
                                self.preloadedPlayers[target.key] = prepared
                            }
                        }
                    }
                }
            }
        }
    }

    private func cancelAllPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    private func advanceToNextParagraphOrChapter() {
        spanTrackingTask?.cancel()
        if currentSegmentIndex + 1 < currentSegments.count {
            currentSegmentIndex += 1
            if let seg = currentSegments[safe: currentSegmentIndex] {
                currentParagraphIndex = seg.paragraphIndex
            }
            playCurrentSegment(seekTo: 0)
            return
        }
        let lastCoveredParagraph = currentSegments.last?.spans.last?.paragraphIndex ?? currentParagraphIndex
        currentSegments = []
        currentSegmentIndex = 0

        guard let chapter = chapters[safe: currentChapterIndex] else {
            stop()
            return
        }

        if lastCoveredParagraph + 1 < chapter.paragraphs.count {
            currentParagraphIndex = lastCoveredParagraph + 1
            playCurrentParagraph()
        } else {
            // Reached end of chapter
            if sleepTimerOption == .endOfChapter {
                pause()
                sleepTimerOption = .off
                return
            }
            if currentChapterIndex + 1 < chapters.count {
                currentChapterIndex += 1
                currentParagraphIndex = 0
                playCurrentParagraph()
            } else {
                stop()
            }
        }
    }

    private func notifyProgress() {
        let ch = currentChapterIndex
        let para = currentParagraphIndex
        DispatchQueue.main.async { [weak self] in
            self?.onChapterOrParagraphChanged?(ch, para)
            self?.onProgressPersisted?(ch, para, 0)
        }
    }

    // MARK: - AVAudioPlayerDelegate & AVSpeechSynthesizerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor in
            guard self.isPlaying, let activePlayer = self.audioPlayer, ObjectIdentifier(activePlayer) == playerID else { return }
            self.audioPlayer = nil
            self.advanceToNextParagraphOrChapter()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor in
            guard self.isPlaying, let activePlayer = self.audioPlayer, ObjectIdentifier(activePlayer) == playerID else { return }
            self.audioPlayer = nil
            self.advanceToNextParagraphOrChapter()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let utteranceID = ObjectIdentifier(utterance)
        let matchesActive = (activeUtteranceID == utteranceID)
        Task { @MainActor in
            let isOfflineMode = self.isUsingOfflineFallback
                || self.isTempOfflineCurrentParagraph
                || ReaderSettings.shared.ttsEngine == .systemOffline
            guard self.isPlaying, isOfflineMode, matchesActive else { return }
            self.isTempOfflineCurrentParagraph = false
            self.advanceToNextParagraphOrChapter()
        }
    }

    // MARK: - System Audio Session & Now Playing

    private func configureAudioSession() {
        guard !audioSessionConfigured else { return }
        audioSessionConfigured = true

        if interruptionObserver == nil {
            interruptionObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                guard let self,
                      let userInfo = notification.userInfo,
                      let typeRaw = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                    return
                }
                let optionsRaw = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                Task { @MainActor [weak self] in
                    self?.handleAudioInterruption(type: type, options: options)
                }
            }
        }

        if routeChangeObserver == nil {
            routeChangeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                guard let self,
                      let userInfo = notification.userInfo,
                      let reasonRaw = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw),
                      reason == .oldDeviceUnavailable else {
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self, self.isPlaying else { return }
                    self.wasPlayingBeforeInterruption = false
                    self.pause()
                }
            }
        }

        Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio, options: [])
            try? session.setActive(true)
        }
    }

    private func handleAudioInterruption(
        type: AVAudioSession.InterruptionType,
        options: AVAudioSession.InterruptionOptions
    ) {
        switch type {
        case .began:
            if isPlaying {
                wasPlayingBeforeInterruption = true
                pause()
            }
        case .ended:
            guard wasPlayingBeforeInterruption, isActive else {
                wasPlayingBeforeInterruption = false
                return
            }
            wasPlayingBeforeInterruption = false
            // AirPods Conversation Awareness & some voice interruptions may omit .shouldResume,
            // so re-activate the audio session (with retry) and resume if we were playing before interruption.
            if options.contains(.shouldResume) || !isPlaying {
                Task.detached(priority: .userInitiated) {
                    let delays: [UInt64] = [250, 500]
                    for delayMs in delays {
                        try? await Task.sleep(for: .milliseconds(delayMs))
                        let session = AVAudioSession.sharedInstance()
                        let activated = (try? session.setActive(true)) != nil
                        if activated { break }
                    }
                    await MainActor.run { [weak self] in
                        guard let self, self.isActive, !self.isPlaying else { return }
                        self.resume()
                    }
                }
            }
        @unknown default:
            break
        }
    }

    private func configureRemoteCommandsIfNeeded() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true
        Self.nowPlayingQueue.async { [weak self] in
            let center = MPRemoteCommandCenter.shared()
            center.playCommand.isEnabled = true
            center.playCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.resume() }
                return .success
            }
            center.pauseCommand.isEnabled = true
            center.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.pause() }
                return .success
            }
            center.togglePlayPauseCommand.isEnabled = true
            center.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.togglePlayPause() }
                return .success
            }
            center.nextTrackCommand.isEnabled = true
            center.nextTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.nextChapter() }
                return .success
            }
            center.previousTrackCommand.isEnabled = true
            center.previousTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in self?.previousChapter() }
                return .success
            }
        }
    }

    private func updateNowPlayingInfo() {
        let bookTitle = currentBookTitle
        let totalChapters = max(1, chapters.count)
        let chapterNum = currentChapterIndex + 1
        let chapterTitle = chapters[safe: currentChapterIndex]?.title ?? ""
        let displayTitle = chapterTitle.isEmpty ? bookTitle : chapterTitle

        let progressPercent: Int
        if chapters.count > 1 {
            progressPercent = Int(((Double(currentChapterIndex) / Double(chapters.count - 1)) * 100.0).rounded())
        } else {
            let pCount = max(1, currentChapterParagraphCount)
            progressPercent = Int(((Double(currentParagraphIndex + 1) / Double(pCount)) * 100.0).rounded())
        }

        let authorPart = currentAuthor.trimmingCharacters(in: .whitespacesAndNewlines)
        let bookPart = authorPart.isEmpty ? bookTitle : "\(bookTitle) · \(authorPart)"
        let displaySubtitle = "\(bookPart) · 第\(chapterNum)/\(totalChapters)章 (\(progressPercent)%)"

        // Estimate chapter duration & elapsed time via cached prefix sums (O(1) per segment)
        let rate = max(0.5, ReaderSettings.shared.ttsRate)
        let paragraphs = chapters[safe: currentChapterIndex]?.paragraphs ?? []
        let prefix: [TimeInterval]
        if let cached = cachedDurationPrefix,
           cached.chapterIndex == currentChapterIndex,
           cached.count == paragraphs.count,
           abs(cached.rate - rate) < 0.01 {
            prefix = cached.prefix
        } else {
            let charsPerSecond = 4.8 * rate
            var built: [TimeInterval] = []
            built.reserveCapacity(paragraphs.count + 1)
            built.append(0)
            var running: TimeInterval = 0
            for para in paragraphs {
                running += max(1.2, Double(para.count) / charsPerSecond)
                built.append(running)
            }
            cachedDurationPrefix = (currentChapterIndex, paragraphs.count, rate, built)
            prefix = built
        }

        let totalDuration = prefix.last ?? 1.0
        let elapsedBeforeCurrent = currentParagraphIndex < prefix.count ? prefix[currentParagraphIndex] : totalDuration
        let currentSegmentElapsed = audioPlayer?.currentTime ?? pausedAudioTime
        let clampedTotal = max(1.0, totalDuration)
        let clampedElapsed = min(clampedTotal, max(0, elapsedBeforeCurrent + currentSegmentElapsed))

        let playbackRate = isPlaying ? 1.0 : 0.0
        let cover = currentCoverImage

        Self.nowPlayingQueue.async {
            let artworkImage = cover ?? Self.makeFallbackArtworkImage(title: bookTitle)
            let artwork = MPMediaItemArtwork(boundsSize: artworkImage.size) { @Sendable _ in artworkImage }

            let info: [String: Any] = [
                MPMediaItemPropertyTitle: displayTitle,
                MPMediaItemPropertyArtist: displaySubtitle,
                MPMediaItemPropertyAlbumTitle: bookTitle,
                MPMediaItemPropertyPlaybackDuration: clampedTotal,
                MPNowPlayingInfoPropertyElapsedPlaybackTime: clampedElapsed,
                MPNowPlayingInfoPropertyPlaybackRate: playbackRate,
                MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
                MPNowPlayingInfoPropertyChapterNumber: chapterNum,
                MPNowPlayingInfoPropertyChapterCount: totalChapters,
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                MPMediaItemPropertyArtwork: artwork
            ]
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    nonisolated private static func makeFallbackArtworkImage(title: String) -> UIImage {
        if let cached = cachedFallbackArtwork, cached.title == title {
            return cached.image
        }
        let size = CGSize(width: 300, height: 300)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            let cgCtx = ctx.cgContext
            let colors = [
                UIColor(red: 0.96, green: 0.45, blue: 0.22, alpha: 1).cgColor,
                UIColor(red: 0.82, green: 0.24, blue: 0.16, alpha: 1).cgColor
            ]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                cgCtx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            let initial = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
            let displayChar = initial.isEmpty ? "书" : initial
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 120, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.92)
            ]
            let textSize = (displayChar as NSString).size(withAttributes: attrs)
            let rect = CGRect(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2,
                width: textSize.width,
                height: textSize.height
            )
            (displayChar as NSString).draw(in: rect, withAttributes: attrs)
        }
        cachedFallbackArtwork = (title: title, image: image)
        return image
    }
    /// 清洗朗读文本中的冗余引号、装饰符号和重复标点，保留用于自然停顿的句读标点，减轻 TTS 合成负担（不影响界面正文显示）
    nonisolated private static func sanitizeTextForTTS(_ text: String) -> String {
        var s = text
        // 移除零宽字符与软连字符
        for ch in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}", "\u{00AD}"] {
            s = s.replacingOccurrences(of: ch, with: "")
        }
        // 移除不发音或易导致异常停顿的成对括号/引号及装饰性符号
        let stripChars = CharacterSet(charactersIn: "“”\"‘’'「」『』《》〈〉【】〔〕（）()[]{}★☆●○◆◇■□▲△▼▽※•·＊*~～=+|\\<>^_#@─━")
        s = s.unicodeScalars.filter { !stripChars.contains($0) }.map(String.init).joined()

        // 连续破折号 / 省略号归一化为短停顿逗号，避免朗读器逐字念出或卡顿
        s = s.replacingOccurrences(of: #"(?:—{2,}|-{2,}|…+|\.{3,})"#, with: "，", options: .regularExpression)
        // 连续重复标点压缩为单个
        s = s.replacingOccurrences(of: #"[，,]{2,}"#, with: "，", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[。\.]{2,}"#, with: "。", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[！!]{2,}"#, with: "！", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[？\?]{2,}"#, with: "？", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[；;]{2,}"#, with: "；", options: .regularExpression)
        // 压缩多余空白
        s = s.replacingOccurrences(of: #"[ \t　]+"#, with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)

        guard s.contains(where: { $0.isLetter || $0.isNumber }) else {
            return ""
        }
        return s
    }

    /// 超长单段按句末标点切分为不超过 maxLength 的片段，防止单次 TTS 请求耗时过长或超时
    nonisolated private static func splitLongTextForTTS(_ text: String, maxLength: Int) -> [String] {
        guard text.count > maxLength else { return [text] }
        let separators = CharacterSet(charactersIn: "。！？；\n!?;\r")
        var chunks: [String] = []
        var current = ""

        for scalar in text.unicodeScalars {
            current.unicodeScalars.append(scalar)
            if current.count >= maxLength && separators.contains(scalar) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { chunks.append(trimmed) }
                current = ""
            } else if current.count >= maxLength + 120 {
                // 极端无标点长句硬切
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { chunks.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { chunks.append(tail) }
        return chunks.isEmpty ? [text] : chunks
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
