import SwiftData
import SwiftUI

struct ReplaceRulesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ReplaceRule.createdAt, order: .reverse) private var rules: [ReplaceRule]

    @AppStorage("aiFilter.enabled") private var aiFilterEnabled = false
    @AppStorage("aiFilter.baseURL") private var aiBaseURL = "https://api.openai.com/v1"
    @AppStorage("aiFilter.model") private var aiModel = "gpt-4o-mini"
    @State private var aiAPIKey = KeychainService.loadAIFilterKey() ?? ""

    @State private var showAddRuleSheet = false
    @State private var editingRule: ReplaceRule?
    @State private var isTestingAI = false
    @State private var aiTestResult: (ok: Bool, message: String)?
    @State private var newName = ""
    @State private var newPattern = ""
    @State private var newReplacement = ""
    @State private var newIsRegex = false
    @State private var newScope = ""

    var defaultScope: String = ""

    var body: some View {
        List {
            Section {
                Toggle("开启 AI 智能广告过滤", isOn: $aiFilterEnabled)
                TextField("API Base URL", text: $aiBaseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("模型名称（如 gpt-4o-mini / deepseek-chat）", text: $aiModel)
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
            } header: {
                Text("AI 章节净化（OpenAI 兼容接口）")
            } footer: {
                Text("开启后可在阅读页一键或自动识别并剔除网站水印、求票 PS、翻页提示等广告段落，不改动小说正文。")
            }

            Section {
                if rules.isEmpty {
                    Text("暂无替换规则，点击右上角「+」添加，或一键导入常用去广告规则。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(rules) { rule in
                        HStack {
                            Button {
                                newName = rule.name
                                newPattern = rule.pattern
                                newReplacement = rule.replacement
                                newIsRegex = rule.isRegex
                                newScope = rule.scope
                                editingRule = rule
                                showAddRuleSheet = true
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(rule.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        if rule.isRegex {
                                            Text("正则")
                                                .font(.caption2)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.blue.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.blue)
                                        }
                                        if !rule.scope.isEmpty {
                                            Text(rule.scope)
                                                .font(.caption2)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.14), in: Capsule())
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                    Text("\(rule.pattern) → \(rule.replacement.isEmpty ? "（删除）" : rule.replacement)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { rule.isEnabled = $0 }
                            ))
                            .labelsHidden()
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            modelContext.delete(rules[idx])
                        }
                    }
                }
            } header: {
                HStack {
                    Text("手动与正则替换规则 (\(rules.count))")
                    Spacer()
                    Button("导入内置规则") {
                        seedDefaultRules()
                    }
                    .font(.caption)
                }
            }
        }
        .ttsMiniPlayerBottomInset()
        .navigationTitle("净化与替换规则")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editingRule = nil
                    newName = ""
                    newPattern = ""
                    newReplacement = ""
                    newIsRegex = false
                    newScope = defaultScope
                    showAddRuleSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddRuleSheet) {
            NavigationStack {
                Form {
                    Section("规则内容") {
                        TextField("规则名称（如：屏蔽网站广告）", text: $newName)
                        TextField("匹配文本或正则表达式", text: $newPattern)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("替换为（留空表示直接删除）", text: $newReplacement)
                        Toggle("使用正则表达式", isOn: $newIsRegex)
                        TextField("生效范围（留空表示全局生效）", text: $newScope)
                    }
                }
                .navigationTitle(editingRule == nil ? "新增净化规则" : "编辑净化规则")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") {
                            editingRule = nil
                            showAddRuleSheet = false
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let pat = newPattern
                            guard !pat.isEmpty else { return }
                            let title = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let resolvedName = title.isEmpty ? "自定义规则" : title
                            let resolvedScope = newScope.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let existing = editingRule {
                                existing.name = resolvedName
                                existing.pattern = pat
                                existing.replacement = newReplacement
                                existing.isRegex = newIsRegex
                                existing.scope = resolvedScope
                            } else {
                                modelContext.insert(
                                    ReplaceRule(
                                        name: resolvedName,
                                        pattern: pat,
                                        replacement: newReplacement,
                                        isRegex: newIsRegex,
                                        isEnabled: true,
                                        scope: resolvedScope
                                    )
                                )
                            }
                            editingRule = nil
                            newName = ""
                            newPattern = ""
                            newReplacement = ""
                            newIsRegex = false
                            showAddRuleSheet = false
                        }
                        .disabled(newPattern.isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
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

    private func seedDefaultRules() {
        for tpl in ContentFilterService.builtInRuleTemplates {
            let exists = rules.contains { $0.pattern == tpl.pattern }
            if !exists {
                modelContext.insert(
                    ReplaceRule(
                        name: tpl.name,
                        pattern: tpl.pattern,
                        replacement: tpl.replacement,
                        isRegex: tpl.isRegex,
                        isEnabled: true,
                        scope: "",
                        isBuiltIn: true
                    )
                )
            }
        }
    }
}
