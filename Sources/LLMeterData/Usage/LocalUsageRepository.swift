import Foundation
import LLMeterDomain

/// `UsageRepository` over the local provider slices: DeepSeek records
/// from CC Switch (preferred) or Claude agent logs (fallback) — or,
/// when the user declares Claude Code runs DeepSeek exclusively,
/// from the Claude logs with every record attributed to DeepSeek —
/// plus Antigravity IDE conversation databases, merged with the
/// daily archive. The home directory is injectable so tests never
/// touch the real one.
public struct LocalUsageRepository: UsageRepository {
    var homeDirectory: URL
    var archiveStore: ArchiveStore

    init(homeDirectory: URL, archiveStore: ArchiveStore) {
        self.homeDirectory = homeDirectory
        self.archiveStore = archiveStore
    }

    public init() {
        self.init(
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
            archiveStore: .defaultStore()
        )
    }

    var claudeRoots: [ScanRoot] {
        [
            ScanRoot(
                url: homeDirectory.appendingPathComponent(
                    ".claude/projects", isDirectory: true
                ),
                displayPath: "~/.claude/projects"
            ),
            ScanRoot(
                url: homeDirectory.appendingPathComponent(
                    ".config/claude/projects", isDirectory: true
                ),
                displayPath: "~/.config/claude/projects"
            )
        ]
    }

    var ccSwitchDatabase: ScanRoot {
        ScanRoot(
            url: homeDirectory.appendingPathComponent(
                ".cc-switch/cc-switch.db"
            ),
            displayPath: "~/.cc-switch/cc-switch.db"
        )
    }

    var antigravityDirectories: [ScanRoot] {
        [
            ScanRoot(
                url: homeDirectory.appendingPathComponent(
                    ".gemini/antigravity-ide/conversations", isDirectory: true
                ),
                displayPath: "~/.gemini/antigravity-ide/conversations"
            ),
            ScanRoot(
                url: homeDirectory.appendingPathComponent(
                    ".gemini/antigravity/conversations", isDirectory: true
                ),
                displayPath: "~/.gemini/antigravity/conversations"
            )
        ]
    }

    /// Runs a full scan, updates the archive, and returns the merged
    /// daily totals with diagnostics from the same scan. Safe to call
    /// off the main thread.
    public func scan(
        attributeClaudeCodeToDeepSeek: Bool
    ) -> ScanResult {
        let claudeLogs = ClaudeLogParser.scan(
            roots: claudeRoots,
            attributeAllModelsToDeepSeek: attributeClaudeCodeToDeepSeek
        )
        let ccSwitch = CCSwitchScanner.scan(database: ccSwitchDatabase)
        // Source precedence: when CC Switch has DeepSeek records,
        // they are the DeepSeek source and JSONL records are
        // ignored — the same generation can appear in both, and
        // counting both would double it. JSONL is the fallback for
        // harnesses that record the real model name. The JSONL
        // scan still runs either way so diagnostics can show the
        // model names actually present in the logs.
        //
        // Alias attribution overrides the precedence: the user has
        // declared Claude Code runs DeepSeek exclusively, so the
        // logs are the complete source and CC Switch records are
        // ignored (still counted in diagnostics) to avoid double
        // counting the same generations.
        let deepSeekRecords: [UsageRecord]
        let activeSource: ScanDiagnostics.DeepSeekSource
        if attributeClaudeCodeToDeepSeek {
            deepSeekRecords = claudeLogs.records
            activeSource = .claudeLogsAliasAttribution
        } else if !ccSwitch.records.isEmpty {
            deepSeekRecords = ccSwitch.records
            activeSource = .ccSwitch
        } else if !claudeLogs.records.isEmpty {
            deepSeekRecords = claudeLogs.records
            activeSource = .claudeLogs
        } else {
            deepSeekRecords = []
            activeSource = .none
        }
        let antigravity = AntigravityScanner.scan(
            directories: antigravityDirectories
        )
        let fresh = Aggregation.dailyTotals(
            from: deepSeekRecords + antigravity.records
        )
        let merged = Aggregation.merged(archiveStore.load(), fresh)
        archiveStore.save(merged)
        return ScanResult(
            dailyTotals: merged,
            diagnostics: ScanDiagnostics(
                scannedAt: Date(),
                deepSeek: ScanDiagnostics.DeepSeekDiagnostics(
                    directories: claudeLogs.directories,
                    jsonlFileCount: claudeLogs.jsonlFileCount,
                    linesRead: claudeLogs.linesRead,
                    matchedRecordCount: claudeLogs.records.count,
                    modelCounts: claudeLogs.modelCounts,
                    ccSwitchDatabase: ScanDiagnostics.SourceDirectory(
                        displayPath: ccSwitchDatabase.displayPath,
                        exists: ccSwitch.databaseExists
                    ),
                    ccSwitchRowsFound: ccSwitch.rowsFound,
                    ccSwitchRowsUsed: ccSwitch.rowsUsed,
                    activeSource: activeSource
                ),
                antigravity: antigravity.diagnostics
            )
        )
    }
}
