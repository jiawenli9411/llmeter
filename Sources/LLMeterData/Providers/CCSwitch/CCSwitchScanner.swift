import CSQLite3
import Foundation
import LLMeterDomain

/// Reads DeepSeek usage from CC Switch's local request records.
///
/// When DeepSeek runs inside Claude Code through CC Switch, the
/// Claude session logs record only the Claude model alias the role
/// was mapped from (e.g. `claude-opus-5-5`), so the JSONL model
/// filter can never see it. CC Switch's own database
/// (`~/.cc-switch/cc-switch.db`, table `proxy_request_logs`) records
/// the real upstream model per request, for both routed requests
/// and session-log imports.
///
/// Only the request id, provider id, model name, token counts,
/// status code, and timestamp are selected. `error_message` and
/// `session_id` are never selected, and the database is opened
/// read-only. A missing database or table means no records, not an
/// error.
enum CCSwitchScanner {
    struct ScanOutcome {
        var records: [UsageRecord]
        var databaseExists: Bool
        /// Rows matching DeepSeek (by model or provider id), before
        /// status/zero/timestamp filtering and deduplication.
        var rowsFound: Int
        /// Records kept, after filtering and deduplication.
        var rowsUsed: Int { records.count }
    }

    /// A row counts as DeepSeek when the model name contains
    /// "deepseek", or when the provider id does (a DeepSeek provider
    /// whose requests were recorded under a Claude alias model is
    /// still DeepSeek usage). Session-log imports carry
    /// provider_id `_session` and match on the model name.
    static func scan(database root: ScanRoot) -> ScanOutcome {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(
            atPath: root.url.path,
            isDirectory: &isDirectory
        ) && !isDirectory.boolValue
        guard exists else {
            return ScanOutcome(records: [], databaseExists: false, rowsFound: 0)
        }

        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(root.url.path, &database, flags, nil) == SQLITE_OK,
              let database else {
            if let database {
                sqlite3_close(database)
            }
            return ScanOutcome(records: [], databaseExists: true, rowsFound: 0)
        }
        defer { sqlite3_close(database) }

        // Never wait long on a database CC Switch is writing to.
        sqlite3_busy_timeout(database, 250)

        var statement: OpaquePointer?
        let sql = """
            SELECT request_id, provider_id, model, input_tokens, \
            output_tokens, cache_read_tokens, cache_creation_tokens, \
            status_code, created_at FROM proxy_request_logs \
            WHERE lower(model) LIKE '%deepseek%' \
            OR lower(provider_id) LIKE '%deepseek%'
            """
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            // No such table (older CC Switch): no records.
            return ScanOutcome(records: [], databaseExists: true, rowsFound: 0)
        }
        defer { sqlite3_finalize(statement) }

        var rowsFound = 0
        var byKey: [String: UsageRecord] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            rowsFound += 1
            let requestID = textColumn(statement, 0)
            let providerID = textColumn(statement, 1)
            let model = textColumn(statement, 2)
            // The WHERE clause already matched; re-check in Swift so
            // the rule lives in one readable place.
            guard model.lowercased().contains("deepseek")
                    || providerID.lowercased().contains("deepseek") else {
                continue
            }
            // Failed routed requests (status >= 400) are not usage,
            // even if partial token counts were recorded. Session
            // imports carry a success status.
            let statusCode = sqlite3_column_int64(statement, 7)
            guard statusCode < 400 else { continue }

            let input = tokenCount(statement, 3)
            let output = tokenCount(statement, 4)
            let cacheRead = tokenCount(statement, 5)
            let cacheCreation = tokenCount(statement, 6)
            let total = input + output + cacheRead + cacheCreation
            guard total > 0 else { continue }

            let createdAt = sqlite3_column_int64(statement, 8)
            guard let timestamp = date(fromCreatedAt: createdAt) else {
                continue
            }

            let dedupeKey = requestID.isEmpty
                ? "ccswitch:\(createdAt)|\(total)|\(model)"
                : "ccswitch:\(requestID)"
            let record = UsageRecord(
                provider: .deepseek,
                timestamp: timestamp,
                totals: TokenTotals(
                    input: input,
                    output: output,
                    cacheRead: cacheRead,
                    cacheCreation: cacheCreation,
                    thinking: 0,
                    totalTokens: total
                ),
                dedupeKey: dedupeKey
            )
            if let existing = byKey[dedupeKey] {
                if record.totals.totalTokens > existing.totals.totalTokens {
                    byKey[dedupeKey] = record
                }
            } else {
                byKey[dedupeKey] = record
            }
        }
        return ScanOutcome(
            records: Array(byKey.values),
            databaseExists: true,
            rowsFound: rowsFound
        )
    }

    /// `created_at` is a unix timestamp; the unit is not documented,
    /// so it is detected by magnitude: seconds (~1.7e9 today),
    /// milliseconds (~1.7e12), or microseconds (~1.7e15).
    /// Implausible values (before 2020, more than a day in the
    /// future) are rejected rather than filed under a wrong day,
    /// matching the Antigravity decoder's bounds.
    static func date(fromCreatedAt value: Int64) -> Date? {
        guard value > 0 else { return nil }
        let interval: TimeInterval
        switch value {
        case ..<100_000_000_000:
            interval = TimeInterval(value)
        case ..<100_000_000_000_000:
            interval = TimeInterval(value) / 1_000
        default:
            interval = TimeInterval(value) / 1_000_000
        }
        let date = Date(timeIntervalSince1970: interval)
        let earliest = Date(timeIntervalSince1970: 1_577_836_800) // 2020-01-01
        guard date >= earliest, date <= Date().addingTimeInterval(86_400) else {
            return nil
        }
        return date
    }

    private static func textColumn(
        _ statement: OpaquePointer,
        _ index: Int32
    ) -> String {
        guard let text = sqlite3_column_text(statement, index) else {
            return ""
        }
        return String(cString: text)
    }

    private static func tokenCount(
        _ statement: OpaquePointer,
        _ index: Int32
    ) -> Int {
        let value = sqlite3_column_int64(statement, index)
        guard value > 0, value <= Int64(Int.max) else { return 0 }
        return Int(value)
    }
}
