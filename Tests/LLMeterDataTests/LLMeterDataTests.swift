import CSQLite3
import Foundation
import XCTest
@testable import LLMeterData
import LLMeterDomain

final class ClaudeLogParserTests: XCTestCase {
    private func line(
        model: String,
        messageID: String,
        requestID: String,
        input: Int,
        output: Int,
        cacheRead: Int = 0,
        cacheCreation: Int = 0,
        timestamp: String = "2026-12-25T10:00:00.000Z"
    ) -> String {
        """
        {"timestamp":"\(timestamp)","requestId":"\(requestID)",\
        "message":{"id":"\(messageID)","model":"\(model)",\
        "usage":{"input_tokens":\(input),"output_tokens":\(output),\
        "cache_read_input_tokens":\(cacheRead),\
        "cache_creation_input_tokens":\(cacheCreation)}}}
        """
    }

    func testKeepsOnlyDeepSeekModels() {
        let outcome = ClaudeLogParser.parse(lines: [
            line(model: "deepseek-chat", messageID: "m1", requestID: "r1", input: 100, output: 20),
            line(model: "claude-sonnet-4", messageID: "m2", requestID: "r2", input: 100, output: 20),
            line(model: "DeepSeek-Reasoner", messageID: "m3", requestID: "r3", input: 50, output: 10)
        ])
        XCTAssertEqual(outcome.records.count, 2)
        XCTAssertEqual(outcome.records.reduce(0) { $0 + $1.totals.totalTokens }, 180)
    }

    func testDedupeKeepsLargerTotal() {
        let outcome = ClaudeLogParser.parse(lines: [
            line(model: "deepseek-chat", messageID: "m1", requestID: "r1", input: 100, output: 5),
            line(model: "deepseek-chat", messageID: "m1", requestID: "r1", input: 100, output: 40),
            line(model: "deepseek-chat", messageID: "m1", requestID: "r1", input: 100, output: 40)
        ])
        XCTAssertEqual(outcome.records.count, 1)
        XCTAssertEqual(outcome.records.first?.totals.output, 40)
        XCTAssertEqual(outcome.records.first?.totals.totalTokens, 140)
    }

    func testCacheFields() {
        let outcome = ClaudeLogParser.parse(lines: [
            line(
                model: "deepseek-chat", messageID: "m1", requestID: "r1",
                input: 100, output: 20, cacheRead: 300, cacheCreation: 100
            )
        ])
        XCTAssertEqual(outcome.records.first?.totals.totalTokens, 520)
        XCTAssertEqual(outcome.records.first?.totals.cacheRead, 300)
        XCTAssertEqual(outcome.records.first?.totals.cacheCreation, 100)
    }

    func testAliasAttributionCountsEveryModelExceptSynthetic() {
        let lines = [
            line(model: "claude-opus-5-5", messageID: "m1", requestID: "r1", input: 100, output: 20, cacheRead: 300),
            line(model: "deepseek-chat", messageID: "m2", requestID: "r2", input: 50, output: 10),
            line(model: "<synthetic>", messageID: "m3", requestID: "r3", input: 999, output: 999)
        ]
        let attributed = ClaudeLogParser.parse(
            lines: lines,
            attributeAllModelsToDeepSeek: true
        )
        XCTAssertEqual(attributed.records.count, 2)
        XCTAssertEqual(
            attributed.records.reduce(0) { $0 + $1.totals.totalTokens },
            420 + 60
        )
        // Cache fields survive, so the hit rate still computes.
        let alias = attributed.records.first {
            $0.totals.cacheRead == 300
        }
        XCTAssertEqual(alias?.totals.cacheHitRate, 0.75)
        // Same lines with the flag off: only the DeepSeek model.
        let filtered = ClaudeLogParser.parse(lines: lines)
        XCTAssertEqual(filtered.records.count, 1)
        XCTAssertEqual(filtered.records.first?.totals.totalTokens, 60)
    }

    func testSkipsMalformedAndZeroLines() {
        let outcome = ClaudeLogParser.parse(lines: [
            "",
            "not json",
            #"{"message":{"model":"deepseek-chat"}}"#,
            line(model: "deepseek-chat", messageID: "m1", requestID: "r1", input: 0, output: 0)
        ])
        XCTAssertTrue(outcome.records.isEmpty)
    }
}

final class AntigravityUsageTests: XCTestCase {
    // Hand-built protobuf encoding helpers for fixtures.
    private func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value > 0
        return bytes
    }

    private func varintField(_ number: Int, _ value: UInt64) -> [UInt8] {
        varint(UInt64(number << 3)) + varint(value)
    }

    private func bytesField(_ number: Int, _ payload: [UInt8]) -> [UInt8] {
        varint(UInt64((number << 3) | 2)) + varint(UInt64(payload.count)) + payload
    }

    func testDecodesUsageMetadata() {
        let seconds = UInt64(Date().timeIntervalSince1970) - 3600
        let timestamp = varintField(1, seconds) + varintField(2, 500_000_000)
        let usage = varintField(2, 1_000)      // prompt (uncached input)
            + varintField(3, 300)              // candidates (total output)
            + varintField(5, 2_000)            // cached
            + varintField(9, 120)              // thoughts
            + varintField(10, 180)             // response tokens
        let metadata = Data(bytesField(1, timestamp) + bytesField(9, usage))

        let decoded = AntigravityUsage.decode(metadata: metadata)
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.totals.input, 1_000)
        XCTAssertEqual(decoded?.totals.output, 300)
        XCTAssertEqual(decoded?.totals.cacheRead, 2_000)
        XCTAssertEqual(decoded?.totals.thinking, 120)
        // Thinking is inside output, so it is not added again.
        XCTAssertEqual(decoded?.totals.totalTokens, 3_300)
        XCTAssertEqual(
            decoded?.timestamp.timeIntervalSince1970 ?? 0,
            Double(seconds) + 0.5,
            accuracy: 0.001
        )
    }

    func testRejectsMissingUsageOrTimestamp() {
        let seconds = UInt64(Date().timeIntervalSince1970) - 60
        let onlyTimestamp = Data(bytesField(1, varintField(1, seconds)))
        XCTAssertNil(AntigravityUsage.decode(metadata: onlyTimestamp))

        let onlyUsage = Data(bytesField(9, varintField(2, 10)))
        XCTAssertNil(AntigravityUsage.decode(metadata: onlyUsage))

        XCTAssertNil(AntigravityUsage.decode(metadata: Data([0xFF, 0xFF])))
    }
}

final class ArchiveStoreTests: XCTestCase {
    func testArchiveRoundTripInTempDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ArchiveStore(
            fileURL: directory.appendingPathComponent("archive.json")
        )
        let daily: DailyTotals = [
            "2026-12-25": ["antigravity": TokenTotals(input: 3, totalTokens: 9)]
        ]
        store.save(daily)
        XCTAssertEqual(store.load(), daily)
    }

    func testMissingArchiveLoadsAsEmpty() {
        let store = ArchiveStore(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathComponent("archive.json")
        )
        XCTAssertEqual(store.load(), [:])
    }
}

final class DeepSeekBalanceParsingTests: XCTestCase {
    func testPrefersCNYBalance() {
        let data = Data("""
        {"is_available":true,"balance_infos":[
          {"currency":"USD","total_balance":"12.00"},
          {"currency":"CNY","total_balance":"86.40"}
        ]}
        """.utf8)
        XCTAssertEqual(DeepSeekBalanceClient.parseBalance(data: data) ?? 0, 86.40, accuracy: 0.001)
    }

    func testFallsBackToFirstBalance() {
        let data = Data("""
        {"is_available":true,"balance_infos":[
          {"currency":"USD","total_balance":"12.00"}
        ]}
        """.utf8)
        XCTAssertEqual(DeepSeekBalanceClient.parseBalance(data: data) ?? 0, 12.00, accuracy: 0.001)
    }

    func testRejectsMalformedResponses() {
        XCTAssertNil(DeepSeekBalanceClient.parseBalance(data: Data("not json".utf8)))
        XCTAssertNil(DeepSeekBalanceClient.parseBalance(
            data: Data(#"{"is_available":false,"balance_infos":[]}"#.utf8)
        ))
    }
}

final class SettingsRepositoryTests: XCTestCase {
    func testDefaultsAndRoundTrip() throws {
        let suiteName = "LLMeterTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let repository = UserDefaultsSettingsRepository(defaults: defaults)

        // First run: honest defaults, Antigravity remaining starts full.
        let initial = repository.load()
        XCTAssertEqual(initial.claudeQuotaPercent, 0)
        XCTAssertEqual(initial.antigravityQuotaRemainingPercent, 100)
        XCTAssertEqual(initial.deepSeekBudget, 100)
        XCTAssertFalse(initial.attributeClaudeCodeToDeepSeek)

        let saved = ManualSettings(
            claudeQuotaPercent: 62,
            claudeResetNote: "周一重置",
            geminiQuotaPercent: 45,
            geminiResetNote: "21:00 重置",
            antigravityQuotaRemainingPercent: 38,
            deepSeekBudget: 200,
            deepSeekManualBalance: 86.40,
            attributeClaudeCodeToDeepSeek: true
        )
        repository.save(saved)
        XCTAssertEqual(repository.load(), saved)
    }
}

final class ScanDiagnosticsTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    private func logLine(model: String, messageID: String) -> String {
        """
        {"timestamp":"2026-12-25T10:00:00.000Z","requestId":"r-\(messageID)",\
        "message":{"id":"\(messageID)","model":"\(model)",\
        "usage":{"input_tokens":100,"output_tokens":20}}}
        """
    }

    func testModelCountsCoverUnmatchedModels() {
        let outcome = ClaudeLogParser.parse(lines: [
            logLine(model: "claude-sonnet-4", messageID: "m1"),
            logLine(model: "claude-sonnet-4", messageID: "m2"),
            logLine(model: "some-other-model", messageID: "m3"),
            "not json",
            ""
        ])
        XCTAssertTrue(outcome.records.isEmpty)
        XCTAssertEqual(outcome.linesRead, 4)
        XCTAssertEqual(
            outcome.modelCounts,
            [
                ScanDiagnostics.ModelCount(model: "claude-sonnet-4", count: 2),
                ScanDiagnostics.ModelCount(model: "some-other-model", count: 1)
            ]
        )
    }

    func testModelCountsAreCapped() {
        let lines = (0..<30).map {
            logLine(model: "model-\($0)", messageID: "m\($0)")
        }
        let outcome = ClaudeLogParser.parse(lines: lines)
        XCTAssertEqual(outcome.modelCounts.count, ClaudeLogParser.modelCountLimit)
    }

    func testDeepSeekScanDiagnosticsInTempDirectory() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let projects = home.appendingPathComponent(
            ".claude/projects/project-a", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: projects,
            withIntermediateDirectories: true
        )
        let log = [
            logLine(model: "deepseek-chat", messageID: "m1"),
            logLine(model: "claude-sonnet-4", messageID: "m2")
        ].joined(separator: "\n")
        try log.write(
            to: projects.appendingPathComponent("session.jsonl"),
            atomically: true,
            encoding: .utf8
        )
        try "ignored".write(
            to: projects.appendingPathComponent("notes.txt"),
            atomically: true,
            encoding: .utf8
        )

        let repository = LocalUsageRepository(
            homeDirectory: home,
            archiveStore: ArchiveStore(
                fileURL: home.appendingPathComponent("archive.json")
            )
        )
        let result = repository.scan(attributeClaudeCodeToDeepSeek: false)
        let deepSeek = result.diagnostics.deepSeek
        XCTAssertEqual(
            deepSeek.directories,
            [
                ScanDiagnostics.SourceDirectory(
                    displayPath: "~/.claude/projects", exists: true
                ),
                ScanDiagnostics.SourceDirectory(
                    displayPath: "~/.config/claude/projects", exists: false
                )
            ]
        )
        XCTAssertEqual(deepSeek.jsonlFileCount, 1)
        XCTAssertEqual(deepSeek.linesRead, 2)
        XCTAssertEqual(deepSeek.matchedRecordCount, 1)
        XCTAssertEqual(deepSeek.modelCounts.count, 2)
        // No CC Switch database in this home: JSONL is the source.
        XCTAssertEqual(deepSeek.ccSwitchDatabase.exists, false)
        XCTAssertEqual(deepSeek.ccSwitchRowsFound, 0)
        XCTAssertEqual(deepSeek.ccSwitchRowsUsed, 0)
        XCTAssertEqual(deepSeek.activeSource, .claudeLogs)
        // The one matched record lands in the daily totals.
        let total = result.dailyTotals.values
            .flatMap { $0.values }
            .reduce(0) { $0 + $1.totalTokens }
        XCTAssertEqual(total, 120)
    }

    func testAntigravityScanCountsPbAndUnreadableDb() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let conversations = home.appendingPathComponent(
            ".gemini/antigravity-ide/conversations", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: conversations,
            withIntermediateDirectories: true
        )
        for name in ["a.pb", "b.pb"] {
            try Data([0x01]).write(
                to: conversations.appendingPathComponent(name)
            )
        }
        // Not a SQLite database: counted, reported unreadable, no rows.
        try Data("not a database".utf8).write(
            to: conversations.appendingPathComponent("c.db")
        )

        let outcome = AntigravityScanner.scan(directories: [
            ScanRoot(
                url: conversations,
                displayPath: "~/.gemini/antigravity-ide/conversations"
            ),
            ScanRoot(
                url: home.appendingPathComponent(
                    ".gemini/antigravity/conversations", isDirectory: true
                ),
                displayPath: "~/.gemini/antigravity/conversations"
            )
        ])
        let diagnostics = outcome.diagnostics
        XCTAssertTrue(outcome.records.isEmpty)
        XCTAssertEqual(diagnostics.directories.map(\.exists), [true, false])
        XCTAssertEqual(diagnostics.databaseFileCount, 1)
        XCTAssertEqual(diagnostics.pbFileCount, 2)
        XCTAssertEqual(diagnostics.unreadableDatabaseCount, 1)
        XCTAssertEqual(diagnostics.plannerRowsExamined, 0)
        XCTAssertEqual(diagnostics.rowsDecoded, 0)
        XCTAssertEqual(diagnostics.rowsSkipped, 0)
    }
}

final class CCSwitchScannerTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    /// Creates `~/.cc-switch/cc-switch.db` under a temp home with the
    /// real table's relevant columns and the given INSERT statements.
    private func makeDatabase(home: URL, inserts: [String]) throws -> URL {
        let directory = home.appendingPathComponent(
            ".cc-switch", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent("cc-switch.db")
        var database: OpaquePointer?
        XCTAssertEqual(
            sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil),
            SQLITE_OK
        )
        let databaseHandle = try XCTUnwrap(database)
        defer { sqlite3_close(databaseHandle) }
        let schema = """
            CREATE TABLE proxy_request_logs (
                request_id TEXT PRIMARY KEY,
                provider_id TEXT NOT NULL,
                app_type TEXT NOT NULL,
                model TEXT NOT NULL,
                request_model TEXT,
                input_tokens INTEGER NOT NULL,
                output_tokens INTEGER NOT NULL,
                cache_read_tokens INTEGER NOT NULL,
                cache_creation_tokens INTEGER NOT NULL,
                status_code INTEGER NOT NULL,
                error_message TEXT,
                session_id TEXT,
                created_at INTEGER NOT NULL,
                data_source TEXT NOT NULL DEFAULT 'proxy'
            );
            """
        XCTAssertEqual(
            sqlite3_exec(databaseHandle, schema, nil, nil, nil), SQLITE_OK
        )
        for insert in inserts {
            XCTAssertEqual(
                sqlite3_exec(databaseHandle, insert, nil, nil, nil), SQLITE_OK
            )
        }
        return url
    }

    private func insert(
        requestID: String,
        providerID: String,
        model: String,
        input: Int,
        output: Int,
        cacheRead: Int = 0,
        cacheCreation: Int = 0,
        status: Int = 200,
        createdAt: Int64
    ) -> String {
        """
        INSERT INTO proxy_request_logs (request_id, provider_id, app_type, \
        model, input_tokens, output_tokens, cache_read_tokens, \
        cache_creation_tokens, status_code, created_at) VALUES \
        ('\(requestID)', '\(providerID)', 'claude', '\(model)', \
        \(input), \(output), \(cacheRead), \(cacheCreation), \
        \(status), \(createdAt));
        """
    }

    /// DeepSeek rows in seconds and milliseconds, a provider-id match
    /// under an alias model, an error row, a zero row, and a
    /// non-DeepSeek row that must not be read at all.
    private func standardInserts() -> [String] {
        let seconds = Int64(Date().timeIntervalSince1970) - 3600
        return [
            insert(
                requestID: "r1", providerID: "_session",
                model: "deepseek-v4-pro",
                input: 100, output: 20, cacheRead: 300,
                createdAt: seconds
            ),
            insert(
                requestID: "r2", providerID: "_session",
                model: "deepseek-v4-pro",
                input: 50, output: 10,
                createdAt: seconds * 1000
            ),
            insert(
                requestID: "r3", providerID: "_session",
                model: "claude-opus-5-5",
                input: 999, output: 999,
                createdAt: seconds
            ),
            insert(
                requestID: "r4", providerID: "deepseek",
                model: "claude-opus-5-5",
                input: 10, output: 5,
                createdAt: seconds
            ),
            insert(
                requestID: "r5", providerID: "_session",
                model: "deepseek-v4-pro",
                input: 500, output: 500, status: 500,
                createdAt: seconds
            ),
            insert(
                requestID: "r6", providerID: "_session",
                model: "deepseek-v4-pro",
                input: 0, output: 0,
                createdAt: seconds
            )
        ]
    }

    func testReadsDeepSeekRowsWithFiltering() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let url = try makeDatabase(home: home, inserts: standardInserts())

        let outcome = CCSwitchScanner.scan(database: ScanRoot(
            url: url, displayPath: "~/.cc-switch/cc-switch.db"
        ))
        XCTAssertTrue(outcome.databaseExists)
        // r1, r2, r4, r5, r6 match; r3 does not.
        XCTAssertEqual(outcome.rowsFound, 5)
        // Error-status and zero rows are dropped.
        XCTAssertEqual(outcome.rowsUsed, 3)
        XCTAssertEqual(
            outcome.records.reduce(0) { $0 + $1.totals.totalTokens },
            420 + 60 + 15
        )
        XCTAssertTrue(outcome.records.allSatisfy { $0.provider == .deepseek })
    }

    func testMissingDatabaseAndMissingTable() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }

        let missing = CCSwitchScanner.scan(database: ScanRoot(
            url: home.appendingPathComponent(".cc-switch/cc-switch.db"),
            displayPath: "~/.cc-switch/cc-switch.db"
        ))
        XCTAssertFalse(missing.databaseExists)
        XCTAssertTrue(missing.records.isEmpty)
        XCTAssertEqual(missing.rowsFound, 0)

        // A file that is not a database: exists, but no records.
        let directory = home.appendingPathComponent(
            ".cc-switch", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        let garbage = directory.appendingPathComponent("cc-switch.db")
        try Data("not a database".utf8).write(to: garbage)
        let unreadable = CCSwitchScanner.scan(database: ScanRoot(
            url: garbage, displayPath: "~/.cc-switch/cc-switch.db"
        ))
        XCTAssertTrue(unreadable.databaseExists)
        XCTAssertTrue(unreadable.records.isEmpty)
        XCTAssertEqual(unreadable.rowsFound, 0)
    }

    func testCreatedAtUnitsAndBounds() {
        let seconds = Int64(Date().timeIntervalSince1970) - 60
        XCTAssertEqual(
            CCSwitchScanner.date(fromCreatedAt: seconds)?
                .timeIntervalSince1970 ?? 0,
            Double(seconds), accuracy: 0.001
        )
        XCTAssertEqual(
            CCSwitchScanner.date(fromCreatedAt: seconds * 1000)?
                .timeIntervalSince1970 ?? 0,
            Double(seconds), accuracy: 0.001
        )
        XCTAssertEqual(
            CCSwitchScanner.date(fromCreatedAt: seconds * 1_000_000)?
                .timeIntervalSince1970 ?? 0,
            Double(seconds), accuracy: 0.001
        )
        XCTAssertNil(CCSwitchScanner.date(fromCreatedAt: 0))
        XCTAssertNil(CCSwitchScanner.date(fromCreatedAt: 1_000_000_000))
    }

    private func writeClaudeLog(home: URL) throws {
        let projects = home.appendingPathComponent(
            ".claude/projects/project-a", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: projects, withIntermediateDirectories: true
        )
        let line = """
            {"timestamp":"2026-12-25T10:00:00.000Z","requestId":"jr1",\
            "message":{"id":"jm1","model":"deepseek-chat",\
            "usage":{"input_tokens":100,"output_tokens":20}}}
            """
        try line.write(
            to: projects.appendingPathComponent("session.jsonl"),
            atomically: true, encoding: .utf8
        )
    }

    private func repository(home: URL) -> LocalUsageRepository {
        LocalUsageRepository(
            homeDirectory: home,
            archiveStore: ArchiveStore(
                fileURL: home.appendingPathComponent("archive.json")
            )
        )
    }

    private func deepSeekTotal(_ result: ScanResult) -> Int {
        result.dailyTotals.values
            .compactMap { $0[CountableProvider.deepseek.rawValue] }
            .reduce(0) { $0 + $1.totalTokens }
    }

    func testCCSwitchTakesPrecedenceOverClaudeLogs() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeClaudeLog(home: home)
        _ = try makeDatabase(home: home, inserts: standardInserts())

        let result = repository(home: home).scan(attributeClaudeCodeToDeepSeek: false)
        // CC Switch total only; the JSONL record (120) is not added.
        XCTAssertEqual(deepSeekTotal(result), 495)
        let diagnostics = result.diagnostics.deepSeek
        XCTAssertEqual(diagnostics.activeSource, .ccSwitch)
        XCTAssertTrue(diagnostics.ccSwitchDatabase.exists)
        XCTAssertEqual(diagnostics.ccSwitchRowsFound, 5)
        XCTAssertEqual(diagnostics.ccSwitchRowsUsed, 3)
        // JSONL diagnostics are still reported.
        XCTAssertEqual(diagnostics.matchedRecordCount, 1)
    }

    func testAliasAttributionIgnoresCCSwitchRecords() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        // Alias + synthetic records in the Claude logs.
        let projects = home.appendingPathComponent(
            ".claude/projects/project-a", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: projects, withIntermediateDirectories: true
        )
        let log = [
            "{\"timestamp\":\"2026-12-25T10:00:00.000Z\",\"requestId\":\"jr1\","
                + "\"message\":{\"id\":\"jm1\",\"model\":\"claude-opus-5-5\","
                + "\"usage\":{\"input_tokens\":100,\"output_tokens\":20}}}",
            "{\"timestamp\":\"2026-12-25T10:01:00.000Z\",\"requestId\":\"jr2\","
                + "\"message\":{\"id\":\"jm2\",\"model\":\"<synthetic>\","
                + "\"usage\":{\"input_tokens\":999,\"output_tokens\":999}}}"
        ].joined(separator: "\n")
        try log.write(
            to: projects.appendingPathComponent("session.jsonl"),
            atomically: true, encoding: .utf8
        )
        _ = try makeDatabase(home: home, inserts: standardInserts())

        let result = repository(home: home).scan(
            attributeClaudeCodeToDeepSeek: true
        )
        // Log total only (120): the synthetic line is excluded and
        // the CC Switch records (495) are not added on top.
        XCTAssertEqual(deepSeekTotal(result), 120)
        let diagnostics = result.diagnostics.deepSeek
        XCTAssertEqual(
            diagnostics.activeSource, .claudeLogsAliasAttribution
        )
        XCTAssertEqual(diagnostics.matchedRecordCount, 1)
        // CC Switch rows are still reported in diagnostics.
        XCTAssertEqual(diagnostics.ccSwitchRowsFound, 5)
        XCTAssertEqual(diagnostics.ccSwitchRowsUsed, 3)
    }

    func testFallsBackToClaudeLogsWhenCCSwitchHasNoDeepSeekRows() throws {
        let home = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeClaudeLog(home: home)
        let seconds = Int64(Date().timeIntervalSince1970) - 3600
        _ = try makeDatabase(home: home, inserts: [
            insert(
                requestID: "r1", providerID: "_session",
                model: "claude-opus-5-5",
                input: 999, output: 999,
                createdAt: seconds
            )
        ])

        let result = repository(home: home).scan(attributeClaudeCodeToDeepSeek: false)
        XCTAssertEqual(deepSeekTotal(result), 120)
        let diagnostics = result.diagnostics.deepSeek
        XCTAssertEqual(diagnostics.activeSource, .claudeLogs)
        XCTAssertTrue(diagnostics.ccSwitchDatabase.exists)
        XCTAssertEqual(diagnostics.ccSwitchRowsFound, 0)
        XCTAssertEqual(diagnostics.ccSwitchRowsUsed, 0)
    }
}

final class AntigravityScannerDatabaseTests: XCTestCase {
    // Hand-built protobuf encoding helpers for the metadata fixture.
    private func varint(_ value: UInt64) -> [UInt8] {
        var value = value
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value > 0
        return bytes
    }

    private func varintField(_ number: Int, _ value: UInt64) -> [UInt8] {
        varint(UInt64(number << 3)) + varint(value)
    }

    private func bytesField(_ number: Int, _ payload: [UInt8]) -> [UInt8] {
        varint(UInt64((number << 3) | 2)) + varint(UInt64(payload.count)) + payload
    }

    private func metadataHex() -> String {
        let seconds = UInt64(Date().timeIntervalSince1970) - 3600
        let timestamp = varintField(1, seconds)
        let usage = varintField(2, 1_000)
            + varintField(3, 300)
            + varintField(5, 2_000)
            + varintField(9, 120)
        let metadata = bytesField(1, timestamp) + bytesField(9, usage)
        return metadata.map { String(format: "%02x", $0) }.joined()
    }

    private func temporaryCopyCount() -> Int {
        let contents = (try? FileManager.default.contentsOfDirectory(
            atPath: FileManager.default.temporaryDirectory.path
        )) ?? []
        return contents.filter { $0.hasPrefix("LLMeterAntigravity-") }.count
    }

    /// A WAL-mode conversation database whose writer connection is
    /// still open (so the row lives in the `-wal` sidecar) must scan
    /// through the copy-to-temp path, and the copy must be deleted.
    func testScansWALDatabaseAndCleansUpCopy() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let conversations = home.appendingPathComponent(
            ".gemini/antigravity-ide/conversations", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: conversations, withIntermediateDirectories: true
        )
        let url = conversations.appendingPathComponent("conv-1.db")

        var database: OpaquePointer?
        XCTAssertEqual(
            sqlite3_open_v2(
                url.path, &database,
                SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil
            ),
            SQLITE_OK
        )
        let handle = try XCTUnwrap(database)
        defer { sqlite3_close(handle) }
        let setup = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE steps (
                idx INTEGER, step_type INTEGER,
                metadata BLOB, step_payload TEXT
            );
            INSERT INTO steps VALUES (0, 15, X'\(metadataHex())', 'text');
            INSERT INTO steps VALUES (1, 3, NULL, 'text');
            """
        XCTAssertEqual(sqlite3_exec(handle, setup, nil, nil, nil), SQLITE_OK)

        let copiesBefore = temporaryCopyCount()
        let outcome = AntigravityScanner.scan(directories: [
            ScanRoot(
                url: conversations,
                displayPath: "~/.gemini/antigravity-ide/conversations"
            )
        ])

        XCTAssertEqual(outcome.records.count, 1)
        XCTAssertEqual(outcome.records.first?.totals.totalTokens, 3_300)
        XCTAssertEqual(outcome.diagnostics.databaseFileCount, 1)
        XCTAssertEqual(outcome.diagnostics.unreadableDatabaseCount, 0)
        XCTAssertEqual(outcome.diagnostics.plannerRowsExamined, 1)
        XCTAssertEqual(outcome.diagnostics.rowsDecoded, 1)
        XCTAssertEqual(outcome.diagnostics.rowsSkipped, 0)
        XCTAssertEqual(temporaryCopyCount(), copiesBefore)
    }
}
