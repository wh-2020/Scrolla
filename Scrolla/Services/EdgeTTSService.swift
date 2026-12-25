import CryptoKit
import Foundation

enum EdgeTTSError: LocalizedError {
    case invalidURL
    case httpError(Int)
    case serverError(code: String, message: String)
    case emptyAudio
    case websocketError

    var errorDescription: String? {
        switch self {
        case .invalidURL: "无效的 Edge TTS 服务地址"
        case .httpError(let code): "Edge TTS 服务返回异常 (HTTP \(code))"
        case .serverError(let code, let message): "Edge TTS 错误 [\(code)]：\(message)"
        case .emptyAudio: "Edge TTS 返回空音频"
        case .websocketError: "Edge TTS WebSocket 连接失败"
        }
    }
}

enum EdgeTTSService {
    struct VoiceItem: Identifiable, Hashable, Sendable, Decodable {
        let id: String
        let displayName: String
        let locale: String
        let gender: String

        var friendlyName: String {
            Self.friendlyChineseMap[id] ?? "\(displayName) (\(locale))"
        }

        private static let friendlyChineseMap: [String: String] = [
            "zh-CN-XiaoxiaoNeural": "晓晓（普通话女声 · 推荐）",
            "zh-CN-YunxiNeural": "云希（普通话男声）",
            "zh-CN-YunyangNeural": "云扬（普通话男声 · 播音）",
            "zh-CN-XiaoyiNeural": "晓伊（普通话女声 · 温柔）",
            "zh-CN-YunjianNeural": "云健（普通话男声 · 小说）",
            "zh-CN-YunxiaNeural": "云夏（普通话男声 · 少年）",
            "zh-CN-liaoning-XiaobeiNeural": "晓北（东北话女声）",
            "zh-CN-shaanxi-XiaoniNeural": "晓妮（陕西话女声）",
            "zh-HK-HiuMaanNeural": "晓曼（粤语女声）",
            "zh-HK-HiuGaaiNeural": "晓佳（粤语女声）",
            "zh-HK-WanLungNeural": "云龙（粤语男声）",
            "zh-TW-HsiaoChenNeural": "晓臻（台湾女声）",
            "zh-TW-HsiaoYuNeural": "晓雨（台湾女声）",
            "zh-TW-YunJheNeural": "云哲（台湾男声）"
        ]
    }

    static let builtInEdgeVoices: [VoiceItem] = [
        VoiceItem(id: "zh-CN-XiaoxiaoNeural", displayName: "Xiaoxiao", locale: "zh-CN", gender: "Female"),
        VoiceItem(id: "zh-CN-YunxiNeural", displayName: "Yunxi", locale: "zh-CN", gender: "Male"),
        VoiceItem(id: "zh-CN-YunjianNeural", displayName: "Yunjian", locale: "zh-CN", gender: "Male"),
        VoiceItem(id: "zh-CN-XiaoyiNeural", displayName: "Xiaoyi", locale: "zh-CN", gender: "Female"),
        VoiceItem(id: "zh-CN-YunyangNeural", displayName: "Yunyang", locale: "zh-CN", gender: "Male"),
        VoiceItem(id: "zh-CN-YunxiaNeural", displayName: "Yunxia", locale: "zh-CN", gender: "Male"),
        VoiceItem(id: "zh-CN-liaoning-XiaobeiNeural", displayName: "Xiaobei", locale: "zh-CN", gender: "Female"),
        VoiceItem(id: "zh-CN-shaanxi-XiaoniNeural", displayName: "Xiaoni", locale: "zh-CN", gender: "Female"),
        VoiceItem(id: "zh-HK-HiuMaanNeural", displayName: "HiuMaan", locale: "zh-HK", gender: "Female"),
        VoiceItem(id: "zh-HK-HiuGaaiNeural", displayName: "HiuGaai", locale: "zh-HK", gender: "Female"),
        VoiceItem(id: "zh-HK-WanLungNeural", displayName: "WanLung", locale: "zh-HK", gender: "Male"),
        VoiceItem(id: "zh-TW-HsiaoChenNeural", displayName: "HsiaoChen", locale: "zh-TW", gender: "Female"),
        VoiceItem(id: "zh-TW-HsiaoYuNeural", displayName: "HsiaoYu", locale: "zh-TW", gender: "Female"),
        VoiceItem(id: "zh-TW-YunJheNeural", displayName: "YunJhe", locale: "zh-TW", gender: "Male")
    ]

    private struct VoicesEnvelope: Decodable {
        let voices: [VoiceItem]
    }

    private struct HealthResponse: Decodable {
        let status: String
    }

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable {
            let code: String
            let message: String
        }
        let error: Detail
    }

    /// Checks `GET /api/health` (fallback `/health`) and returns round-trip latency in milliseconds.
    static func checkServerHealth(serverURL: String) async throws -> Int {
        let effectiveURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveURL.isEmpty else {
            throw EdgeTTSError.invalidURL
        }
        let trimmedBase = effectiveURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(trimmedBase)/api/health") else {
            throw EdgeTTSError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        let start = CFAbsoluteTimeGetCurrent()
        let (data, response) = try await serverSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EdgeTTSError.httpError(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(HealthResponse.self, from: data)
        guard decoded.status.lowercased() == "ok" else {
            throw EdgeTTSError.httpError(503)
        }
        return Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
    }

    static func fetchServerVoices(serverURL: String, apiKey: String) async throws -> [VoiceItem] {
        let effectiveURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveURL.isEmpty else {
            throw EdgeTTSError.invalidURL
        }
        let trimmedBase = effectiveURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(trimmedBase)/api/voices") else {
            throw EdgeTTSError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let effectiveKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !effectiveKey.isEmpty {
            request.setValue("Bearer \(effectiveKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await serverSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EdgeTTSError.httpError(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(VoicesEnvelope.self, from: data)
        let zhVoices = decoded.voices.filter { $0.locale.lowercased().hasPrefix("zh-") }
        let otherVoices = decoded.voices.filter { !$0.locale.lowercased().hasPrefix("zh-") }
        return zhVoices + otherVoices
    }

    private static let directEndpoint = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1"
    private static let clientVersion = "143.0.3650.75"
    private static let clientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let outputFormat = "audio-24khz-48kbitrate-mono-mp3"

    private static let wsSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 18
        return URLSession(configuration: config)
    }()

    fileprivate static let serverSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 22
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config)
    }()

    /// Synthesizes speech via a self-hosted `DejavuMoe/edgeTTS` server.
    /// Uses native `POST /api/speech` (supports quality, speed, pitchSemitones) unless `/v1/audio/speech` is explicitly specified.
    static func synthesizeViaServer(
        text: String,
        voiceName: String,
        rate: Double,
        pitch: Double = 0,
        quality: EdgeTTSQuality = .standard,
        serverURL: String,
        apiKey: String
    ) async throws -> Data {
        let effectiveURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !effectiveURL.isEmpty else {
            throw EdgeTTSError.invalidURL
        }
        let trimmedBase = effectiveURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isOpenAICompat = trimmedBase.hasSuffix("/v1/audio/speech")
        let endpointStr = (isOpenAICompat || trimmedBase.hasSuffix("/api/speech"))
            ? trimmedBase
            : "\(trimmedBase)/api/speech"
        guard let url = URL(string: endpointStr) else {
            throw EdgeTTSError.invalidURL
        }

        // Normalize DragonHD / extended voice names to standard Edge Neural voice if needed
        let edgeVoice = normalizeEdgeVoiceName(voiceName)
        let clampedSpeed = min(max(rate, 0.5), 2.0)

        let body: [String: Any]
        if isOpenAICompat {
            body = [
                "model": quality.openAIModel,
                "input": text,
                "voice": edgeVoice,
                "speed": clampedSpeed,
                "response_format": "mp3"
            ]
        } else {
            let pitchSemitones = min(max(pitch / 2.0, -12.0), 12.0)
            body = [
                "input": text,
                "voice": edgeVoice,
                "quality": quality.rawValue,
                "speed": clampedSpeed,
                "pitchSemitones": pitchSemitones,
                "volume": 1.0
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 22
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let effectiveKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !effectiveKey.isEmpty {
            request.setValue("Bearer \(effectiveKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await serverSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data) {
                throw EdgeTTSError.serverError(code: envelope.error.code, message: envelope.error.message)
            }
            throw EdgeTTSError.httpError(http.statusCode)
        }
        guard !data.isEmpty else { throw EdgeTTSError.emptyAudio }
        return data
    }

    /// Synthesizes speech directly using Microsoft Edge ReadAloud WebSocket service.
    static func synthesizeDirect(
        text: String,
        voiceName: String,
        rate: Double,
        pitch: Double = 0
    ) async throws -> Data {
        let edgeVoice = normalizeEdgeVoiceName(voiceName)
        let connectionID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let secMsGec = generateSecMsGec()

        var components = URLComponents(string: directEndpoint)!
        components.queryItems = [
            URLQueryItem(name: "TrustedClientToken", value: clientToken),
            URLQueryItem(name: "ConnectionId", value: connectionID),
            URLQueryItem(name: "Sec-MS-GEC", value: secMsGec),
            URLQueryItem(name: "Sec-MS-GEC-Version", value: "2-\(clientVersion)")
        ]
        guard let url = components.url else { throw EdgeTTSError.invalidURL }

        var request = URLRequest(url: url)
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let muid = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
        request.setValue("muid=\(muid);", forHTTPHeaderField: "Cookie")
        request.setValue(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0",
            forHTTPHeaderField: "User-Agent"
        )

        let socket = wsSession.webSocketTask(with: request)
        socket.resume()
        let timeoutTask = Task {
            try await Task.sleep(for: .seconds(10))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer {
            timeoutTask.cancel()
            socket.cancel(with: .normalClosure, reason: nil)
        }

        let ts = isoTimestamp()
        let configPayload = """
        {"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"\(outputFormat)"}}}}
        """
        try await socket.send(.string("X-Timestamp:\(ts)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n\(configPayload)\r\n"))

        let ssml = buildEdgeSSML(text: text, voice: edgeVoice, rate: rate, pitch: pitch)
        let reqID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        try await socket.send(.string("X-RequestId:\(reqID)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(ts)Z\r\nPath:ssml\r\n\r\n\(ssml)"))

        var audioData = Data()
        while true {
            try Task.checkCancellation()
            let message = try await socket.receive()
            switch message {
            case .data(let data):
                if let payload = extractAudioPayload(from: data) {
                    audioData.append(payload)
                }
            case .string(let str):
                let header = str.components(separatedBy: "\r\n\r\n").first ?? ""
                if header.contains("Path:turn.end") {
                    guard !audioData.isEmpty else { throw EdgeTTSError.emptyAudio }
                    return audioData
                }
            @unknown default:
                break
            }
        }
    }

    static func generateSecMsGec(unixTimestamp: Int64 = Int64(Date().timeIntervalSince1970)) -> String {
        let windowsEpochOffset: Int64 = 11_644_473_600
        let bucket = (unixTimestamp + windowsEpochOffset) / 300 * 300
        let ticks = bucket * 10_000_000
        return secMsGecV2(ticksAndToken: "\(ticks)\(clientToken)")
    }

    /// Sec-MS-GEC v2: `"<CS64 checksum>-<SHA-256>"` of Edge's copyright line + ticksAndToken.
    private static func secMsGecV2(ticksAndToken: String) -> String {
        let copyright = "Copyright (C) Microsoft Corporation. All rights reserved."
        let message = Array((copyright + ticksAndToken).utf8)
        let digest = Array(SHA256.hash(data: message))

        let firstKey = (UInt32(digest[0]) | (UInt32(digest[1]) << 8) | (UInt32(digest[2]) << 16) | (UInt32(digest[3]) << 24)) | 1
        let secondKey = (UInt32(digest[4]) | (UInt32(digest[5]) << 8) | (UInt32(digest[6]) << 16) | (UInt32(digest[7]) << 24)) | 1

        let padCount = ((message.count + 7) / 8) * 8
        let padded = message + Array(repeating: UInt8(0), count: padCount - message.count)

        var swapSum: UInt32 = 0
        var lastSwap: UInt32 = 0
        var mix: UInt32 = 0
        var mixSum: UInt32 = 0

        let mixFirst: [UInt32] = [0xCF98B111, 0x87085B9F, 0x12CEB96D, 0x257E1D83]
        let mixSecond: [UInt32] = [0xA27416F5, 0xD38396FF, 0x7C932B89, 0xBFA49F69]

        for offset in stride(from: 0, to: padCount, by: 8) {
            let w0 = UInt32(padded[offset]) | (UInt32(padded[offset + 1]) << 8) | (UInt32(padded[offset + 2]) << 16) | (UInt32(padded[offset + 3]) << 24)
            let w1 = UInt32(padded[offset + 4]) | (UInt32(padded[offset + 5]) << 8) | (UInt32(padded[offset + 6]) << 16) | (UInt32(padded[offset + 7]) << 24)

            let s0 = swapTerm(w0, firstKey, 0xEF0569FB, 0x76F50F34, 0xC3EFEA97)
            lastSwap = swapTerm(w1, secondKey, 0xC31713DB, 0x1881CE3C, 0x35BD1EC9)
            swapSum = swapSum &+ s0 &+ lastSwap

            mix = swapAndMultiply((mix &+ w0) &* firstKey, mixFirst)
            mixSum = mixSum &+ mix
            mix = swapAndMultiply((mix &+ w1) &* secondKey, mixSecond)
            mixSum = mixSum &+ mix
        }

        let cs0 = (lastSwap ^ mix).littleEndian
        let cs1 = (swapSum ^ mixSum).littleEndian
        var csBytes = [UInt8](repeating: 0, count: 8)
        withUnsafeBytes(of: cs0) { csBytes.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: cs1) { csBytes.replaceSubrange(4..<8, with: $0) }

        let csHex = csBytes.map { String(format: "%02X", $0) }.joined()
        let digHex = digest.map { String(format: "%02X", $0) }.joined()
        return "\(csHex)-\(digHex)"
    }

    private static func swapHalves(_ value: UInt32) -> UInt32 {
        (value << 16) | (value >> 16)
    }

    private static func swapTerm(_ word: UInt32, _ key: UInt32, _ m0: UInt32, _ m1: UInt32, _ m2: UInt32) -> UInt32 {
        let sum = word &* key &+ swapHalves(word) &* m0
        let product = swapHalves(sum) &* m1
        return swapHalves(product) &* m2 &+ product
    }

    private static func swapAndMultiply(_ value: UInt32, _ multipliers: [UInt32]) -> UInt32 {
        var v = value
        for m in multipliers {
            v = swapHalves(v) &* m
        }
        return v
    }

    static func normalizeEdgeVoiceName(_ voice: String) -> String {
        if voice.contains("DragonHD") {
            if voice.contains("Yunxi") { return "zh-CN-YunxiNeural" }
            if voice.contains("Xiaochen") { return "zh-CN-XiaoyiNeural" }
            return "zh-CN-XiaoxiaoNeural"
        }
        return voice.isEmpty ? "zh-CN-XiaoxiaoNeural" : voice
    }

    private static func buildEdgeSSML(text: String, voice: String, rate: Double, pitch: Double) -> String {
        let ratePct = Int(((rate - 1.0) * 100.0).rounded())
        let rateStr = ratePct >= 0 ? "+\(ratePct)%" : "\(ratePct)%"
        let pitchHz = Int(pitch.rounded())
        let pitchStr = pitchHz >= 0 ? "+\(pitchHz)Hz" : "\(pitchHz)Hz"
        let locale = voice.split(separator: "-").dropLast().joined(separator: "-")
        let escaped = text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
        return "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='\(locale.isEmpty ? "zh-CN" : locale)'><voice name='\(voice)'><prosody pitch='\(pitchStr)' rate='\(rateStr)' volume='+0%'>\(escaped)</prosody></voice></speak>"
    }

    private static func extractAudioPayload(from data: Data) -> Data? {
        guard data.count >= 2 else { return nil }
        let headerLength = Int(data[0]) << 8 | Int(data[1])
        let payloadStart = 2 + headerLength
        guard payloadStart < data.count else { return nil }
        let headerData = data.subdata(in: 2..<payloadStart)
        if let headerStr = String(data: headerData, encoding: .utf8), headerStr.contains("Path:audio") {
            return data.subdata(in: payloadStart..<data.count)
        }
        return nil
    }

    private static func isoTimestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}

// MARK: - Legado-Compatible Custom HTTP TTS

struct CustomHTTPTTS: Codable, Identifiable, Hashable, Sendable {
    var id: Int64
    var name: String
    var url: String
    var header: String?
    var contentType: String?
    var concurrentRate: String?
    var lastUpdateTime: Int64?

    init(
        id: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        name: String,
        url: String,
        header: String? = nil,
        contentType: String? = nil,
        concurrentRate: String? = nil,
        lastUpdateTime: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.header = header
        self.contentType = contentType
        self.concurrentRate = concurrentRate
        self.lastUpdateTime = lastUpdateTime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let intId = try? container.decode(Int64.self, forKey: .id) {
            self.id = intId
        } else if let strId = try? container.decode(String.self, forKey: .id), let parsed = Int64(strId) {
            self.id = parsed
        } else {
            self.id = Int64(Date().timeIntervalSince1970 * 1000) + Int64.random(in: 1...9999)
        }
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.header = try container.decodeIfPresent(String.self, forKey: .header)
        self.contentType = try container.decodeIfPresent(String.self, forKey: .contentType)
        self.concurrentRate = try container.decodeIfPresent(String.self, forKey: .concurrentRate)
        self.lastUpdateTime = try container.decodeIfPresent(Int64.self, forKey: .lastUpdateTime)
    }
}

enum CustomHTTPTTSError: LocalizedError {
    case noEngineSelected
    case invalidURL
    case invalidImportJSON
    case httpError(Int)
    case textResponse(String)
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .noEngineSelected: "未选择自定义 HTTP TTS 引擎"
        case .invalidURL: "自定义 HTTP TTS 请求地址无效"
        case .invalidImportJSON: "无法解析 HTTP TTS JSON，请检查格式"
        case .httpError(let code): "HTTP TTS 服务返回错误 (HTTP \(code))"
        case .textResponse(let msg): "HTTP TTS 返回异常文本：\(msg)"
        case .emptyAudio: "HTTP TTS 返回空音频"
        }
    }
}

@Observable
@MainActor
final class CustomHTTPTTSStore {
    static let shared = CustomHTTPTTSStore()

    private static let storageKey = "tts.customHTTPEngines.v1"
    var engines: [CustomHTTPTTS] = []

    private init() {
        load()
    }

    func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([CustomHTTPTTS].self, from: data) else {
            engines = []
            return
        }
        engines = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(engines) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    func saveEngine(_ engine: CustomHTTPTTS) {
        var updated = engine
        updated.lastUpdateTime = Int64(Date().timeIntervalSince1970 * 1000)
        if let idx = engines.firstIndex(where: { $0.id == updated.id }) {
            engines[idx] = updated
        } else {
            engines.append(updated)
        }
        persist()
    }

    @discardableResult
    func importJSONData(_ data: Data) throws -> Int {
        let imported = try CustomHTTPTTSService.decodeImport(data)
        for item in imported {
            if let idx = engines.firstIndex(where: { $0.id == item.id || $0.name == item.name }) {
                engines[idx] = item
            } else {
                engines.append(item)
            }
        }
        persist()
        if ReaderSettings.shared.selectedCustomTTSEngineID == 0, let first = engines.first {
            ReaderSettings.shared.selectedCustomTTSEngineID = first.id
        }
        return imported.count
    }

    func delete(id: Int64) {
        engines.removeAll { $0.id == id }
        persist()
        if ReaderSettings.shared.selectedCustomTTSEngineID == id {
            ReaderSettings.shared.selectedCustomTTSEngineID = engines.first?.id ?? 0
        }
    }

    func exportJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(engines),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    func currentEngine(id: Int64) -> CustomHTTPTTS? {
        engines.first(where: { $0.id == id }) ?? engines.first
    }
}

enum CustomHTTPTTSService {
    static func decodeImport(_ data: Data) throws -> [CustomHTTPTTS] {
        let text = decodeText(data)?
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))) ?? ""
        guard let first = text.first else {
            throw CustomHTTPTTSError.invalidImportJSON
        }
        let decoder = JSONDecoder()
        let rawList: [CustomHTTPTTS]
        if first == "{" {
            rawList = [try decoder.decode(CustomHTTPTTS.self, from: Data(text.utf8))]
        } else if first == "[" {
            rawList = try decoder.decode([CustomHTTPTTS].self, from: Data(text.utf8))
        } else {
            throw CustomHTTPTTSError.invalidImportJSON
        }
        let valid = rawList.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !valid.isEmpty else {
            throw CustomHTTPTTSError.invalidImportJSON
        }
        return valid
    }

    private static func decodeText(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: nsEnc))
    }

    static func buildRequest(
        engine: CustomHTTPTTS,
        text: String,
        rate: Double,
        voiceName: String
    ) throws -> URLRequest {
        let trimmedSpec = engine.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSpec.isEmpty else { throw CustomHTTPTTSError.invalidURL }

        let (rawURLTemplate, options) = splitLegadoURLOptions(trimmedSpec)
        let speakSpeed = String(max(1, min(30, Int((rate * 10.0).rounded()))))
        let encodedText = urlEncode(text)
        let encodedVoice = urlEncode(voiceName)

        let resolvedURLStr = rawURLTemplate
            .replacingOccurrences(of: "{{speakText}}", with: encodedText)
            .replacingOccurrences(of: "{{speakSpeed}}", with: speakSpeed)
            .replacingOccurrences(of: "{{speakVoice}}", with: encodedVoice)

        guard let url = URL(string: resolvedURLStr) else {
            throw CustomHTTPTTSError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20

        // Merge engine.header JSON
        if let headerStr = engine.header?.trimmingCharacters(in: .whitespacesAndNewlines),
           !headerStr.isEmpty,
           let headerData = headerStr.data(using: .utf8),
           let headerDict = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any] {
            for (k, v) in headerDict {
                request.setValue("\(v)", forHTTPHeaderField: k)
            }
        }

        // Merge Legado URL options (,{"method":"POST","body":"...","headers":{...}})
        if let options {
            if let method = options["method"] as? String, !method.isEmpty {
                request.httpMethod = method.uppercased()
            }
            if let optHeaders = options["headers"] as? [String: Any] {
                for (k, v) in optHeaders {
                    request.setValue("\(v)", forHTTPHeaderField: k)
                }
            }
            if let bodyTemplate = options["body"] as? String {
                let isJSON = bodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                let textValue = isJSON ? escapeJSONString(text) : urlEncode(text)
                let voiceValue = isJSON ? escapeJSONString(voiceName) : urlEncode(voiceName)
                let bodyStr = bodyTemplate
                    .replacingOccurrences(of: "{{speakText}}", with: textValue)
                    .replacingOccurrences(of: "{{speakSpeed}}", with: speakSpeed)
                    .replacingOccurrences(of: "{{speakVoice}}", with: voiceValue)
                request.httpBody = Data(bodyStr.utf8)
                if request.value(forHTTPHeaderField: "Content-Type") == nil {
                    request.setValue(
                        isJSON ? "application/json; charset=utf-8" : "application/x-www-form-urlencoded; charset=utf-8",
                        forHTTPHeaderField: "Content-Type"
                    )
                }
                if request.httpMethod == nil || request.httpMethod == "GET" {
                    request.httpMethod = "POST"
                }
            }
        }

        return request
    }

    static func synthesize(
        engine: CustomHTTPTTS,
        text: String,
        rate: Double,
        voiceName: String
    ) async throws -> Data {
        let request = try buildRequest(engine: engine, text: text, rate: rate, voiceName: voiceName)
        let (data, response) = try await EdgeTTSService.serverSession.data(for: request)
        if let http = response as? HTTPURLResponse {
            guard (200...299).contains(http.statusCode) else {
                throw CustomHTTPTTSError.httpError(http.statusCode)
            }
            let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if mime.contains("text/") || mime.contains("application/json") {
                let preview = String(data: data.prefix(200), encoding: .utf8) ?? mime
                throw CustomHTTPTTSError.textResponse(preview)
            }
        }
        guard !data.isEmpty else {
            throw CustomHTTPTTSError.emptyAudio
        }
        return data
    }

    private static func splitLegadoURLOptions(_ spec: String) -> (String, [String: Any]?) {
        // Look for Legado suffix: <url>,{...}
        var searchStart = spec.startIndex
        while let commaIdx = spec[searchStart...].firstIndex(of: ",") {
            let afterComma = spec.index(after: commaIdx)
            let tail = spec[afterComma...].trimmingCharacters(in: .whitespacesAndNewlines)
            if tail.hasPrefix("{"),
               let jsonData = tail.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                return (String(spec[..<commaIdx]).trimmingCharacters(in: .whitespacesAndNewlines), dict)
            }
            searchStart = afterComma
        }
        return (spec, nil)
    }

    private static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=/?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func escapeJSONString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}
