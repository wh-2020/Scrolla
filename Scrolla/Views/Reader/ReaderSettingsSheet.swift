import SwiftUI

struct ReaderSettingsSheet: View {
    @Bindable var settings: ReaderSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("字体与字号") {
                    Picker("字体", selection: $settings.fontFamily) {
                        ForEach(ReaderFontFamily.allCases, id: \.self) { font in
                            Text(font.displayName).tag(font)
                        }
                    }

                    HStack {
                        Text("字号")
                        Spacer()
                        Stepper(
                            "\(Int(settings.fontSize)) pt",
                            value: $settings.fontSize,
                            in: 12...36,
                            step: 1
                        )
                    }
                }

                Section("版式与间距") {
                    HStack {
                        Text("行间距")
                        Slider(value: $settings.lineSpacing, in: 2...24, step: 1)
                        Text("\(Int(settings.lineSpacing))")
                            .font(.caption.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                    }

                    HStack {
                        Text("段间距")
                        Slider(value: $settings.paragraphSpacing, in: 4...32, step: 2)
                        Text("\(Int(settings.paragraphSpacing))")
                            .font(.caption.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                    }

                    HStack {
                        Text("左右边距")
                        Slider(value: $settings.horizontalMargin, in: 10...48, step: 2)
                        Text("\(Int(settings.horizontalMargin))")
                            .font(.caption.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                    }

                    Toggle("首行缩进（两字符）", isOn: $settings.firstLineIndent)
                }

                Section("阅读主题") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ReaderTheme.allCases, id: \.self) { theme in
                                themeChip(theme)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("翻页与手势") {
                    Picker("翻页动画", selection: $settings.pageTurnMode) {
                        ForEach(PageTurnMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("点击区域", selection: $settings.tapZoneMode) {
                        ForEach(TapZoneMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                }
            }
            .navigationTitle("排版设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(.ultraThinMaterial)
    }

    private func themeChip(_ theme: ReaderTheme) -> some View {
        let isSelected = settings.theme == theme
        let previewColor: Color = switch theme {
        case .system: Color.gray.opacity(0.25)
        case .paper: Color(red: 0.98, green: 0.97, blue: 0.94)
        case .sepia: Color(red: 0.94, green: 0.89, blue: 0.78)
        case .sage: Color(red: 0.80, green: 0.88, blue: 0.80)
        case .oledDark: Color.black
        }

        return Button {
            settings.theme = theme
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(previewColor)
                    .frame(width: 40, height: 40)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                isSelected ? Color.accentColor : Color.primary.opacity(0.2),
                                lineWidth: isSelected ? 2.5 : 0.5
                            )
                    }
                Text(theme.displayName)
                    .font(.caption)
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }
}
