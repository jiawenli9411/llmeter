import AppKit
import LLMeterDomain
import SwiftUI

public struct SettingsView: View {
    @ObservedObject private var viewModel: SettingsViewModel
    @ObservedObject private var usageViewModel: UsageViewModel

    @State private var apiKeyDraft = ""
    @State private var diagnosticsCopied = false

    public init(viewModel: SettingsViewModel, usageViewModel: UsageViewModel) {
        self.viewModel = viewModel
        self.usageViewModel = usageViewModel
    }

    public var body: some View {
        Form {
            Section("订阅额度") {
                Text("Muse、Gemini 和 Antigravity 没有公开的用量接口，额度百分比在这里手动填写，弹窗圆环显示的就是这些数值。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                quotaField(
                    title: "Muse 已用",
                    percent: $viewModel.claudeQuotaPercent,
                    note: $viewModel.claudeResetNote,
                    notePrompt: "重置说明，如：周一重置"
                )
                quotaField(
                    title: "Gemini 已用",
                    percent: $viewModel.geminiQuotaPercent,
                    note: $viewModel.geminiResetNote,
                    notePrompt: "重置说明，如：21:00 重置"
                )
                HStack {
                    Text("Antigravity 配额剩余")
                    Spacer()
                    Stepper(
                        value: $viewModel.antigravityQuotaRemainingPercent,
                        in: 0...100,
                        step: 1
                    ) {
                        Text("\(Int(viewModel.antigravityQuotaRemainingPercent.rounded()))%")
                            .monospacedDigit()
                    }
                    .fixedSize()
                }
            }

            Section("DeepSeek 用量") {
                Toggle(
                    "Claude Code 用量计入 DeepSeek",
                    isOn: $viewModel.attributeClaudeCodeToDeepSeek
                )
                .onChange(of: viewModel.attributeClaudeCodeToDeepSeek) { _, _ in
                    Task { await usageViewModel.refresh() }
                }
                Text("仅当 Claude Code 只使用 DeepSeek 时开启：日志中的记录将全部计入 DeepSeek。关闭时按 CC Switch 记录统计。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("DeepSeek 余额") {
                HStack {
                    Text("预算（圆环分母）")
                    Spacer()
                    TextField(
                        "预算",
                        value: $viewModel.deepSeekBudget,
                        format: .number
                    )
                    .frame(width: 80)
                    .multilineTextAlignment(.trailing)
                    Text("元")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("手动余额")
                    Spacer()
                    TextField(
                        "手动余额",
                        value: $viewModel.deepSeekManualBalance,
                        format: .number
                    )
                    .frame(width: 80)
                    .multilineTextAlignment(.trailing)
                    Text("元")
                        .foregroundStyle(.secondary)
                }
                Text("保存 API 密钥后，余额改为从 DeepSeek 接口读取，手动余额不再使用。密钥保存在钥匙串中。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                HStack {
                    SecureField("DeepSeek API 密钥", text: $apiKeyDraft)
                    Button("保存密钥") {
                        if viewModel.saveAPIKey(apiKeyDraft) {
                            apiKeyDraft = ""
                            Task { await usageViewModel.refresh() }
                        }
                    }
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    if viewModel.hasSavedKey {
                        Button("删除密钥") {
                            viewModel.deleteAPIKey()
                            Task { await usageViewModel.refresh() }
                        }
                    }
                }
                if viewModel.hasSavedKey {
                    Text("已保存密钥，余额来自 DeepSeek 接口。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Section("通用") {
                Toggle("登录时启动", isOn: $viewModel.launchAtLogin)
                    .onChange(of: viewModel.launchAtLogin) { _, enabled in
                        viewModel.setLaunchAtLogin(enabled)
                    }
                if let launchAtLoginError = viewModel.launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }

            Section("诊断") {
                diagnosticsContent
            }

            Section("数据与隐私") {
                Text("DeepSeek 用量来自本机 CC Switch 的请求记录，没有时改读 Claude 代理的会话日志；开启“Claude Code 用量计入 DeepSeek”后，改为把 Claude Code 日志记录全部计入 DeepSeek；Antigravity 用量来自本机 IDE 的对话数据库。只读取其中的用量数字，不保存对话内容；Antigravity 数据库会先复制到系统临时目录再查询，副本在扫描后立即删除。每日合计保存在本机 Application Support 文件夹中。唯一的网络请求是保存了 API 密钥时的 DeepSeek 余额查询。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 640)
        .onAppear {
            viewModel.refreshExternalState()
            diagnosticsCopied = false
        }
    }

    /// Latest scan diagnostics: what the DeepSeek and Antigravity
    /// scans found. Counts, home-relative paths, and model names
    /// only — no conversation content.
    @ViewBuilder
    private var diagnosticsContent: some View {
        if let diagnostics = usageViewModel.diagnostics {
            Text("最近一次扫描找到的内容。用量显示为 0 时，先看这里：目录是否存在、日志里实际的模型名、对话文件是 db 还是 pb。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            diagnosticRow("扫描时间", scanTimeText(diagnostics.scannedAt))

            Text("DeepSeek")
                .font(.system(size: 12, weight: .semibold))
            diagnosticRow(
                "当前来源",
                diagnostics.deepSeek.activeSource.displayName
            )
            diagnosticRow(
                diagnostics.deepSeek.ccSwitchDatabase.displayPath,
                diagnostics.deepSeek.ccSwitchDatabase.exists ? "存在" : "不存在"
            )
            diagnosticRow(
                "CC Switch DeepSeek 行（找到 / 使用）",
                "\(diagnostics.deepSeek.ccSwitchRowsFound) / "
                    + "\(diagnostics.deepSeek.ccSwitchRowsUsed)"
            )
            ForEach(diagnostics.deepSeek.directories, id: \.displayPath) { directory in
                diagnosticRow(
                    directory.displayPath,
                    directory.exists ? "存在" : "不存在"
                )
            }
            diagnosticRow("jsonl 文件", "\(diagnostics.deepSeek.jsonlFileCount)")
            diagnosticRow("读取行数", "\(diagnostics.deepSeek.linesRead)")
            diagnosticRow(
                "匹配记录（去重后）",
                "\(diagnostics.deepSeek.matchedRecordCount)"
            )
            if diagnostics.deepSeek.modelCounts.isEmpty {
                diagnosticRow("日志中的模型名", "无")
            } else {
                ForEach(diagnostics.deepSeek.modelCounts, id: \.model) { modelCount in
                    diagnosticRow(modelCount.model, "× \(modelCount.count)")
                }
            }

            Text("Antigravity（IDE 对话数据库）")
                .font(.system(size: 12, weight: .semibold))
            ForEach(diagnostics.antigravity.directories, id: \.displayPath) { directory in
                diagnosticRow(
                    directory.displayPath,
                    directory.exists ? "存在" : "不存在"
                )
            }
            diagnosticRow("db 文件", "\(diagnostics.antigravity.databaseFileCount)")
            diagnosticRow(
                "pb 文件（不读取）",
                "\(diagnostics.antigravity.pbFileCount)"
            )
            diagnosticRow(
                "无法读取的 db 文件",
                "\(diagnostics.antigravity.unreadableDatabaseCount)"
            )
            diagnosticRow(
                "planner 行（检查 / 解码 / 跳过）",
                "\(diagnostics.antigravity.plannerRowsExamined) / "
                    + "\(diagnostics.antigravity.rowsDecoded) / "
                    + "\(diagnostics.antigravity.rowsSkipped)"
            )

            HStack {
                Button("复制诊断信息") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(
                        diagnostics.plainTextSummary(),
                        forType: .string
                    )
                    diagnosticsCopied = true
                }
                if diagnosticsCopied {
                    Text("已复制")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("尚未完成第一次扫描。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private func diagnosticRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.system(size: 11))
    }

    private func scanTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private func quotaField(
        title: String,
        percent: Binding<Double>,
        note: Binding<String>,
        notePrompt: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Stepper(value: percent, in: 0...100, step: 1) {
                    Text("\(Int(percent.wrappedValue.rounded()))%")
                        .monospacedDigit()
                }
                .fixedSize()
            }
            TextField(notePrompt, text: note)
        }
    }
}
