import Foundation

struct AzureVoiceOption: Identifiable, Hashable, Sendable {
    var id: String { shortName }
    let shortName: String
    let displayName: String
    let gender: String
    let styles: [String]

    static let builtInChineseVoices: [AzureVoiceOption] = [
        AzureVoiceOption(
            shortName: "zh-CN-Xiaoxiao2:DragonHDFlashLatestNeural",
            displayName: "晓晓 2 · DragonHD Flash（推荐）",
            gender: "Female",
            styles: [""]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-Yunxi2:DragonHDFlashLatestNeural",
            displayName: "云希 2 · DragonHD Flash（男声超拟人）",
            gender: "Male",
            styles: [""]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-Xiaochen:DragonHDLatestNeural",
            displayName: "晓辰 · DragonHD（女声 · 电影质感）",
            gender: "Female",
            styles: [""]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-XiaoxiaoNeural",
            displayName: "晓晓 (女声 · 多情感旁白)",
            gender: "Female",
            styles: ["", "narration-relaxed", "affectionate", "chat", "cheerful", "sad", "angry", "gentle"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-YunxiNeural",
            displayName: "云希 (男声 · 阳光叙述)",
            gender: "Male",
            styles: ["", "narration-relaxed", "cheerful", "sad", "angry", "fearful", "depressed"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-YunjianNeural",
            displayName: "云健 (男声 · 沉稳小说)",
            gender: "Male",
            styles: ["", "narration-relaxed", "sports-commentary", "sad", "angry", "serious"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-XiaoyiNeural",
            displayName: "晓伊 (女声 · 温柔清亮)",
            gender: "Female",
            styles: ["", "affectionate", "cheerful", "sad", "angry", "gentle"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-YunyangNeural",
            displayName: "云扬 (男声 · 专业播音)",
            gender: "Male",
            styles: ["", "narration-professional", "newscast-casual"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-XiaohanNeural",
            displayName: "晓涵 (女声 · 温暖知性)",
            gender: "Female",
            styles: ["", "calm", "cheerful", "sad", "affectionate", "gentle"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-YunfengNeural",
            displayName: "云枫 (男声 · 磁性稳重)",
            gender: "Male",
            styles: ["", "cheerful", "sad", "angry", "serious"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-XiaomengNeural",
            displayName: "晓梦 (女声 · 甜美活泼)",
            gender: "Female",
            styles: ["", "chat"]
        ),
        AzureVoiceOption(
            shortName: "zh-CN-YunzeNeural",
            displayName: "云泽 (男声 · 纪录片旁白)",
            gender: "Male",
            styles: ["", "calm", "documentary-narration", "sad", "angry"]
        )
    ]

    static func styleDisplayName(_ style: String) -> String {
        switch style {
        case "": "默认"
        case "narration-relaxed": "轻松旁白"
        case "narration-professional": "专业旁白"
        case "affectionate": "深情"
        case "chat": "聊天"
        case "cheerful": "欢快"
        case "gentle": "温柔"
        case "sad": "悲伤"
        case "angry": "愤怒"
        case "serious": "严肃"
        case "fearful": "紧张"
        case "depressed": "低沉"
        case "sports-commentary": "激情解说"
        case "newscast-casual": "新闻播报"
        case "calm": "平静"
        case "documentary-narration": "纪录片旁白"
        default: style
        }
    }
}

enum AzureTTSError: LocalizedError {
    case missingCredentials
    case unauthorized
    case quotaOrRateLimited
    case serverError(Int)
    case networkError(Error)
    case emptyAudio

    var errorDescription: String? {
        switch self {
        case .missingCredentials: "未配置 Azure Speech Key 或 Region"
        case .unauthorized: "Azure Speech Key 无效或无权限 (401/403)"
        case .quotaOrRateLimited: "Azure 语音额度耗尽或请求过于频繁 (429)"
        case .serverError(let code): "Azure TTS 服务异常 (HTTP \(code))"
        case .networkError(let error): "网络异常: \(error.localizedDescription)"
        case .emptyAudio: "Azure 返回空音频数据"
        }
    }

    var shouldOfferOfflineFallback: Bool {
        switch self {
        case .missingCredentials, .unauthorized, .quotaOrRateLimited, .networkError, .serverError:
            return true
        case .emptyAudio:
            return true
        }
    }
}

enum AzureTTSService {
    static let commonRegions = [
        "eastasia",
        "southeastasia",
        "eastus",
        "westus2",
        "japaneast",
        "koreacentral",
        "westeurope"
    ]

    static func buildSSML(
        text: String,
        voiceName: String,
        rate: Double,
        pitch: Double,
        style: String
    ) -> String {
        let escapedText = escapeXML(text)
        let ratePercent = Int(((rate - 1.0) * 100.0).rounded())
        let rateString = ratePercent >= 0 ? "+\(ratePercent)%" : "\(ratePercent)%"
        let pitchInt = Int(pitch.rounded())
        let pitchString = pitchInt >= 0 ? "+\(pitchInt)%" : "\(pitchInt)%"

        let innerContent: String
        if style.isEmpty {
            innerContent = """
            <prosody rate="\(rateString)" pitch="\(pitchString)">\(escapedText)</prosody>
            """
        } else {
            innerContent = """
            <mstts:express-as style="\(escapeXML(style))">
                <prosody rate="\(rateString)" pitch="\(pitchString)">\(escapedText)</prosody>
            </mstts:express-as>
            """
        }

        return """
        <speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xmlns:mstts="https://www.w3.org/2001/mstts" xml:lang="zh-CN">
            <voice name="\(escapeXML(voiceName))">
                \(innerContent)
            </voice>
        </speak>
        """
    }

    static func synthesize(
        text: String,
        voiceName: String,
        rate: Double,
        pitch: Double,
        style: String,
        apiKey: String,
        region: String
    ) async throws -> Data {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty, !trimmedRegion.isEmpty else {
            throw AzureTTSError.missingCredentials
        }

        guard let url = URL(string: "https://\(trimmedRegion).tts.speech.microsoft.com/cognitiveservices/v1") else {
            throw AzureTTSError.missingCredentials
        }

        let ssml = buildSSML(text: text, voiceName: voiceName, rate: rate, pitch: pitch, style: style)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue(trimmedKey, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.setValue("application/ssml+xml", forHTTPHeaderField: "Content-Type")
        request.setValue("audio-24khz-48kbitrate-mono-mp3", forHTTPHeaderField: "X-Microsoft-OutputFormat")
        request.setValue("Scrolla-iOS/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = ssml.data(using: .utf8)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw AzureTTSError.networkError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AzureTTSError.emptyAudio
        }

        switch http.statusCode {
        case 200...299:
            guard !data.isEmpty else { throw AzureTTSError.emptyAudio }
            return data
        case 401, 403:
            throw AzureTTSError.unauthorized
        case 429:
            throw AzureTTSError.quotaOrRateLimited
        default:
            throw AzureTTSError.serverError(http.statusCode)
        }
    }

    static func testConnection(apiKey: String, region: String) async throws -> Int {
        let start = CFAbsoluteTimeGetCurrent()
        _ = try await synthesize(
            text: "连接测试成功",
            voiceName: "zh-CN-XiaoxiaoNeural",
            rate: 1.0,
            pitch: 0.0,
            style: "",
            apiKey: apiKey,
            region: region
        )
        return Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
    }

    private static func escapeXML(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
