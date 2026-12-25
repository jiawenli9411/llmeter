import Foundation

/// What one scan of the local sources found, in numbers only.
///
/// Diagnostics exist so a zero in the popover can be explained: the
/// directory may not exist, the logs may hold different model names
/// than the filter expects, or the conversations may be in a format
/// that is not read. Nothing here contains conversation content —
/// only paths (home-relative), file/row counts, and model names.
public struct ScanDiagnostics: Equatable, Sendable {
    public var scannedAt: Date
    public var deepSeek: DeepSeekDiagnostics
    public var antigravity: AntigravityDiagnostics

    public init(
        scannedAt: Date,
        deepSeek: DeepSeekDiagnostics,
        antigravity: AntigravityDiagnostics
    ) {
        self.scannedAt = scannedAt
        self.deepSeek = deepSeek
        self.antigravity = antigravity
    }

    /// One scanned directory. `displayPath` is home-relative
    /// (e.g. `~/.claude/projects`) so diagnostics can be shared
    /// without exposing the account name in the home path.
    public struct SourceDirectory: Equatable, Sendable {
        public var displayPath: String
        public var exists: Bool

        public init(displayPath: String, exists: Bool) {
            self.displayPath = displayPath
            self.exists = exists
        }
    }

    /// How many log lines carried a given model name. Model names are
    /// counted across all parsed lines, not only filter matches, so a
    /// filter that misses (e.g. the harness records a different name)
    /// is visible here.
    public struct ModelCount: Equatable, Sendable {
        public var model: String
        public var count: Int

        public init(model: String, count: Int) {
            self.model = model
            self.count = count
        }
    }

    /// Which local source supplied the DeepSeek records in a scan.
    /// CC Switch records win when present (the same generation can
    /// appear in both sources, and Claude logs record only the
    /// mapped Claude alias when DeepSeek runs through CC Switch);
    /// Claude JSONL is the fallback. When the user has declared
    /// that Claude Code runs DeepSeek exclusively, the logs are
    /// the source and every record counts as DeepSeek
    /// (`claudeLogsAliasAttribution`); CC Switch rows are then
    /// reported here but not counted, to avoid double counting.
    public enum DeepSeekSource: Equatable, Sendable {
        case ccSwitch
        case claudeLogs
        case claudeLogsAliasAttribution
        case none

        public var displayName: String {
            switch self {
            case .ccSwitch: return "CC Switch 记录"
            case .claudeLogs: return "Claude 日志"
            case .claudeLogsAliasAttribution: return "Claude 日志（别名归因）"
            case .none: return "无"
            }
        }
    }

    public struct DeepSeekDiagnostics: Equatable, Sendable {
        public var directories: [SourceDirectory]
        /// `.jsonl` files found under the directories, recursively.
        public var jsonlFileCount: Int
        /// Non-empty log lines examined.
        public var linesRead: Int
        /// JSONL records kept after the model filter and
        /// deduplication (used only when CC Switch has none).
        public var matchedRecordCount: Int
        /// Model names seen, most frequent first, capped by the
        /// scanner (top 20).
        public var modelCounts: [ModelCount]
        /// The CC Switch database (`~/.cc-switch/cc-switch.db`).
        public var ccSwitchDatabase: SourceDirectory
        /// DeepSeek rows found in CC Switch, before filtering.
        public var ccSwitchRowsFound: Int
        /// DeepSeek records kept from CC Switch, after filtering
        /// and deduplication.
        public var ccSwitchRowsUsed: Int
        /// The source whose records were counted in this scan.
        public var activeSource: DeepSeekSource

        public init(
            directories: [SourceDirectory],
            jsonlFileCount: Int,
            linesRead: Int,
            matchedRecordCount: Int,
            modelCounts: [ModelCount],
            ccSwitchDatabase: SourceDirectory,
            ccSwitchRowsFound: Int,
            ccSwitchRowsUsed: Int,
            activeSource: DeepSeekSource
        ) {
            self.directories = directories
            self.jsonlFileCount = jsonlFileCount
            self.linesRead = linesRead
            self.matchedRecordCount = matchedRecordCount
            self.modelCounts = modelCounts
            self.ccSwitchDatabase = ccSwitchDatabase
            self.ccSwitchRowsFound = ccSwitchRowsFound
            self.ccSwitchRowsUsed = ccSwitchRowsUsed
            self.activeSource = activeSource
        }
    }

    public struct AntigravityDiagnostics: Equatable, Sendable {
        public var directories: [SourceDirectory]
        /// `.db` conversation files found (read, read-only).
        public var databaseFileCount: Int
        /// `.pb` conversation files found (counted, never read).
        public var pbFileCount: Int
        /// Planner-response rows returned by the databases.
        public var plannerRowsExamined: Int
        /// Rows whose usage metadata decoded successfully, before
        /// deduplication across stores.
        public var rowsDecoded: Int
        /// Planner rows skipped (missing or undecodable metadata).
        public var rowsSkipped: Int
        /// `.db` files that could not be opened or had no readable
        /// `steps` table.
        public var unreadableDatabaseCount: Int

        public init(
            directories: [SourceDirectory],
            databaseFileCount: Int,
            pbFileCount: Int,
            plannerRowsExamined: Int,
            rowsDecoded: Int,
            rowsSkipped: Int,
            unreadableDatabaseCount: Int
        ) {
            self.directories = directories
            self.databaseFileCount = databaseFileCount
            self.pbFileCount = pbFileCount
            self.plannerRowsExamined = plannerRowsExamined
            self.rowsDecoded = rowsDecoded
            self.rowsSkipped = rowsSkipped
            self.unreadableDatabaseCount = unreadableDatabaseCount
        }
    }

    /// Plain-text summary for the copy button in Settings. Contains
    /// only the counts, home-relative paths, and model names above.
    public func plainTextSummary() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines: [String] = [
            "LLMeter 诊断",
            "扫描时间：\(formatter.string(from: scannedAt))",
            "",
            "DeepSeek"
        ]
        lines.append("当前来源：\(deepSeek.activeSource.displayName)")
        lines.append(directoryLine(deepSeek.ccSwitchDatabase))
        lines.append("CC Switch DeepSeek 行：找到 \(deepSeek.ccSwitchRowsFound)，"
            + "使用 \(deepSeek.ccSwitchRowsUsed)")
        lines += deepSeek.directories.map(directoryLine)
        lines.append("jsonl 文件：\(deepSeek.jsonlFileCount)")
        lines.append("读取行数：\(deepSeek.linesRead)")
        lines.append("匹配记录（去重后）：\(deepSeek.matchedRecordCount)")
        if deepSeek.modelCounts.isEmpty {
            lines.append("日志中的模型名：无")
        } else {
            lines.append("日志中的模型名：")
            lines += deepSeek.modelCounts.map { "  \($0.model) × \($0.count)" }
        }
        lines.append("")
        lines.append("Antigravity（IDE 对话数据库）")
        lines += antigravity.directories.map(directoryLine)
        lines.append("db 文件：\(antigravity.databaseFileCount)")
        lines.append("pb 文件（不读取）：\(antigravity.pbFileCount)")
        lines.append("无法读取的 db 文件：\(antigravity.unreadableDatabaseCount)")
        lines.append("planner 行：检查 \(antigravity.plannerRowsExamined)，"
            + "解码 \(antigravity.rowsDecoded)，跳过 \(antigravity.rowsSkipped)")
        return lines.joined(separator: "\n")
    }

    private func directoryLine(_ directory: SourceDirectory) -> String {
        "\(directory.displayPath)：\(directory.exists ? "存在" : "不存在")"
    }
}

/// The result of one scan: merged daily totals plus the diagnostics
/// describing that same scan.
public struct ScanResult: Equatable, Sendable {
    public var dailyTotals: DailyTotals
    public var diagnostics: ScanDiagnostics

    public init(dailyTotals: DailyTotals, diagnostics: ScanDiagnostics) {
        self.dailyTotals = dailyTotals
        self.diagnostics = diagnostics
    }
}
