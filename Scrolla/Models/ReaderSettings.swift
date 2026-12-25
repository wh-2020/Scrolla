import Foundation
import SwiftUI
import UIKit

enum ReadingMode: String, CaseIterable, Codable, Sendable {
    case reflow = "reflow"
    case original = "original"

    var displayName: String {
        switch self {
        case .reflow: "纯文本重排"
        case .original: "原书排版"
        }
    }
}

enum PageTurnMode: String, CaseIterable, Codable, Sendable {
    case curl = "curl"
    case slide = "slide"
    case scroll = "scroll"
    case none = "none"

    var displayName: String {
        switch self {
        case .curl: "仿真翻页"
        case .slide: "覆盖滑动"
        case .scroll: "平滑滚动"
        case .none: "无动画"
        }
    }
}

enum TapZoneMode: String, CaseIterable, Codable, Sendable {
    case threeZone = "threeZone"
    case oneHanded = "oneHanded"

    var displayName: String {
        switch self {
        case .threeZone: "左/中/右三区"
        case .oneHanded: "单手模式（右/下翻页）"
        }
    }
}

enum ReaderTheme: String, CaseIterable, Codable, Sendable {
    case system = "system"
    case paper = "paper"
    case sepia = "sepia"
    case sage = "sage"
    case oledDark = "oledDark"

    var displayName: String {
        switch self {
        case .system: "跟随系统"
        case .paper: "护眼纸质"
        case .sepia: "羊皮纸"
        case .sage: "浅绿护眼"
        case .oledDark: "夜间纯黑"
        }
    }

    func resolvedPalette(colorScheme: ColorScheme) -> ThemePalette {
        switch self {
        case .system:
            return colorScheme == .dark ? Self.oledDark.resolvedPalette(colorScheme: colorScheme) : Self.paper.resolvedPalette(colorScheme: colorScheme)
        case .paper:
            return ThemePalette(
                background: Color(red: 0.98, green: 0.97, blue: 0.94),
                uiBackground: UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1),
                text: Color(red: 0.15, green: 0.15, blue: 0.16),
                uiText: UIColor(red: 0.15, green: 0.15, blue: 0.16, alpha: 1),
                secondaryText: Color.secondary,
                highlightBackground: UIColor.systemBlue.withAlphaComponent(0.14),
                isDark: false
            )
        case .sepia:
            return ThemePalette(
                background: Color(red: 0.94, green: 0.89, blue: 0.78),
                uiBackground: UIColor(red: 0.94, green: 0.89, blue: 0.78, alpha: 1),
                text: Color(red: 0.24, green: 0.18, blue: 0.12),
                uiText: UIColor(red: 0.24, green: 0.18, blue: 0.12, alpha: 1),
                secondaryText: Color(red: 0.45, green: 0.37, blue: 0.28),
                highlightBackground: UIColor.systemOrange.withAlphaComponent(0.18),
                isDark: false
            )
        case .sage:
            return ThemePalette(
                background: Color(red: 0.80, green: 0.88, blue: 0.80),
                uiBackground: UIColor(red: 0.80, green: 0.88, blue: 0.80, alpha: 1),
                text: Color(red: 0.12, green: 0.20, blue: 0.14),
                uiText: UIColor(red: 0.12, green: 0.20, blue: 0.14, alpha: 1),
                secondaryText: Color(red: 0.28, green: 0.38, blue: 0.30),
                highlightBackground: UIColor.systemTeal.withAlphaComponent(0.18),
                isDark: false
            )
        case .oledDark:
            return ThemePalette(
                background: Color.black,
                uiBackground: UIColor.black,
                text: Color(white: 0.82),
                uiText: UIColor(white: 0.82, alpha: 1),
                secondaryText: Color(white: 0.55),
                highlightBackground: UIColor.systemBlue.withAlphaComponent(0.24),
                isDark: true
            )
        }
    }
}

struct ThemePalette: Sendable {
    let background: Color
    let uiBackground: UIColor
    let text: Color
    let uiText: UIColor
    let secondaryText: Color
    let highlightBackground: UIColor
    let isDark: Bool
}

enum ReaderFontFamily: String, CaseIterable, Codable, Sendable {
    case systemSans = "systemSans"
    case songti = "STSongti-SC-Regular"
    case kaiti = "STKaitiSC-Regular"
    case heiti = "PingFangSC-Regular"

    var displayName: String {
        switch self {
        case .systemSans: "系统默认"
        case .songti: "华文宋体"
        case .kaiti: "华文楷体"
        case .heiti: "苹方黑体"
        }
    }

    func uiFont(size: CGFloat) -> UIFont {
        switch self {
        case .systemSans:
            return UIFont.systemFont(ofSize: size)
        default:
            return UIFont(name: rawValue, size: size) ?? UIFont.systemFont(ofSize: size)
        }
    }
}

enum BookshelfSortOption: String, CaseIterable, Codable, Sendable {
    case lastRead = "lastRead"
    case addedAt = "addedAt"
    case title = "title"

    var displayName: String {
        switch self {
        case .lastRead: "最近阅读"
        case .addedAt: "导入时间"
        case .title: "书名"
        }
    }
}

enum BookshelfViewStyle: String, CaseIterable, Codable, Sendable {
    case grid = "grid"
    case list = "list"
}

enum EdgeTTSQuality: String, CaseIterable, Codable, Sendable, Identifiable {
    case standard = "standard"
    case high = "high"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: "标准音质 (48 kbps)"
        case .high: "高品质 (96 kbps)"
        }
    }

    var openAIModel: String {
        switch self {
        case .standard: "tts-1"
        case .high: "tts-1-hd"
        }
    }
}

enum TTSEngine: String, CaseIterable, Codable, Sendable, Identifiable {
    case edgeDirect = "edgeDirect"
    case edgeServer = "edgeServer"
    case customHTTP = "customHTTP"
    case azure = "azure"
    case systemOffline = "systemOffline"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .edgeDirect: "Edge TTS（内置免费）"
        case .edgeServer: "Edge TTS（自建服务）"
        case .customHTTP: "自定义 HTTP TTS"
        case .azure: "Azure AI 语音"
        case .systemOffline: "系统离线语音"
        }
    }

    var shortName: String {
        switch self {
        case .edgeDirect: "Edge TTS"
        case .edgeServer: "Edge 自建"
        case .customHTTP: "HTTP TTS"
        case .azure: "Azure AI"
        case .systemOffline: "系统离线"
        }
    }
}

@Observable
@MainActor
final class ReaderSettings {
    static let shared = ReaderSettings()

    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: "reader.fontSize") }
    }
    var lineSpacing: Double {
        didSet { defaults.set(lineSpacing, forKey: "reader.lineSpacing") }
    }
    var paragraphSpacing: Double {
        didSet { defaults.set(paragraphSpacing, forKey: "reader.paragraphSpacing") }
    }
    var firstLineIndent: Bool {
        didSet { defaults.set(firstLineIndent, forKey: "reader.firstLineIndent") }
    }
    var horizontalMargin: Double {
        didSet { defaults.set(horizontalMargin, forKey: "reader.horizontalMargin") }
    }
    var verticalMargin: Double {
        didSet { defaults.set(verticalMargin, forKey: "reader.verticalMargin") }
    }
    var fontFamily: ReaderFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: "reader.fontFamily") }
    }
    var theme: ReaderTheme {
        didSet { defaults.set(theme.rawValue, forKey: "reader.theme") }
    }
    var pageTurnMode: PageTurnMode {
        didSet { defaults.set(pageTurnMode.rawValue, forKey: "reader.pageTurnMode") }
    }
    var tapZoneMode: TapZoneMode {
        didSet { defaults.set(tapZoneMode.rawValue, forKey: "reader.tapZoneMode") }
    }

    // TTS Settings
    var ttsEngine: TTSEngine {
        didSet { defaults.set(ttsEngine.rawValue, forKey: "tts.engine") }
    }
    var selectedCustomTTSEngineID: Int64 {
        didSet { defaults.set(selectedCustomTTSEngineID, forKey: "tts.selectedCustomEngineID") }
    }
    var edgeTTSQuality: EdgeTTSQuality {
        didSet { defaults.set(edgeTTSQuality.rawValue, forKey: "tts.edgeQuality") }
    }
    var ttsMultiRoleEnabled: Bool {
        didSet { defaults.set(ttsMultiRoleEnabled, forKey: "tts.multiRoleEnabled") }
    }
    var ttsAIMultiRoleEnabled: Bool {
        didSet { defaults.set(ttsAIMultiRoleEnabled, forKey: "tts.aiMultiRoleEnabled") }
    }
    var ttsMaleVoiceName: String {
        didSet { defaults.set(ttsMaleVoiceName, forKey: "tts.maleVoiceName") }
    }
    var ttsFemaleVoiceName: String {
        didSet { defaults.set(ttsFemaleVoiceName, forKey: "tts.femaleVoiceName") }
    }
    var ttsNarrationVoiceName: String {
        didSet { defaults.set(ttsNarrationVoiceName, forKey: "tts.narrationVoiceName") }
    }
    var ttsOtherVoiceName: String {
        didSet { defaults.set(ttsOtherVoiceName, forKey: "tts.otherVoiceName") }
    }
    var azureRegion: String {
        didSet { defaults.set(azureRegion, forKey: "tts.azureRegion") }
    }
    var ttsVoiceName: String {
        didSet { defaults.set(ttsVoiceName, forKey: "tts.voiceName") }
    }
    var ttsRate: Double {
        didSet { defaults.set(ttsRate, forKey: "tts.rate") }
    }
    var ttsPitch: Double {
        didSet { defaults.set(ttsPitch, forKey: "tts.pitch") }
    }
    var ttsStyle: String {
        didSet { defaults.set(ttsStyle, forKey: "tts.style") }
    }
    var ttsMaxCacheMB: Int {
        didSet { defaults.set(ttsMaxCacheMB, forKey: "tts.maxCacheMB") }
    }
    var hasAzureKey: Bool = false

    func refreshAzureKeyStatus() {
        hasAzureKey = !(KeychainService.loadAzureKey()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private let defaults = UserDefaults.standard

    private init() {
        let d = UserDefaults.standard
        self.fontSize = d.object(forKey: "reader.fontSize") as? Double ?? 19
        self.lineSpacing = d.object(forKey: "reader.lineSpacing") as? Double ?? 10
        self.paragraphSpacing = d.object(forKey: "reader.paragraphSpacing") as? Double ?? 14
        self.firstLineIndent = d.object(forKey: "reader.firstLineIndent") as? Bool ?? true
        self.horizontalMargin = d.object(forKey: "reader.horizontalMargin") as? Double ?? 22
        self.verticalMargin = d.object(forKey: "reader.verticalMargin") as? Double ?? 44
        self.fontFamily = ReaderFontFamily(rawValue: d.string(forKey: "reader.fontFamily") ?? "") ?? .songti
        self.theme = ReaderTheme(rawValue: d.string(forKey: "reader.theme") ?? "") ?? .system
        self.pageTurnMode = PageTurnMode(rawValue: d.string(forKey: "reader.pageTurnMode") ?? "") ?? .slide
        self.tapZoneMode = TapZoneMode(rawValue: d.string(forKey: "reader.tapZoneMode") ?? "") ?? .threeZone

        self.ttsEngine = TTSEngine(rawValue: d.string(forKey: "tts.engine") ?? "") ?? .edgeDirect
        self.selectedCustomTTSEngineID = d.object(forKey: "tts.selectedCustomEngineID") as? Int64 ?? 0
        self.edgeTTSQuality = EdgeTTSQuality(rawValue: d.string(forKey: "tts.edgeQuality") ?? "") ?? .standard
        self.ttsMultiRoleEnabled = d.object(forKey: "tts.multiRoleEnabled") as? Bool ?? false
        self.ttsAIMultiRoleEnabled = d.object(forKey: "tts.aiMultiRoleEnabled") as? Bool ?? false
        self.ttsMaleVoiceName = d.string(forKey: "tts.maleVoiceName") ?? "zh-CN-YunxiNeural"
        self.ttsFemaleVoiceName = d.string(forKey: "tts.femaleVoiceName") ?? "zh-CN-XiaoyiNeural"
        self.ttsNarrationVoiceName = d.string(forKey: "tts.narrationVoiceName") ?? "zh-CN-YunjianNeural"
        self.ttsOtherVoiceName = d.string(forKey: "tts.otherVoiceName") ?? "zh-CN-YunxiaNeural"
        self.azureRegion = d.string(forKey: "tts.azureRegion") ?? "eastasia"
        self.ttsVoiceName = d.string(forKey: "tts.voiceName") ?? "zh-CN-Xiaoxiao2:DragonHDFlashLatestNeural"
        self.ttsRate = d.object(forKey: "tts.rate") as? Double ?? 1.0
        self.ttsPitch = d.object(forKey: "tts.pitch") as? Double ?? 0.0
        self.ttsStyle = d.string(forKey: "tts.style") ?? ""
        self.ttsMaxCacheMB = d.object(forKey: "tts.maxCacheMB") as? Int ?? 500
        self.hasAzureKey = !(KeychainService.loadAzureKey()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}
