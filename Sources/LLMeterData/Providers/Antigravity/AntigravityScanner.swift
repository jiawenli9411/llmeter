import CSQLite3
import LLMeterDomain
import Foundation

/// Reads Antigravity IDE usage from its local conversation databases.
///
/// Each conversation is a SQLite file with a `steps` table; planner
/// responses (step_type 15) carry usage numbers in the `metadata` blob.
/// `step_payload` (which contains conversation text) is never
/// selected. Older encrypted `.pb` conversations are counted for
/// diagnostics but never read.
///
/// The databases run in WAL mode, and a plain read-only open fails
/// ("unable to open database file") when SQLite cannot create or
/// recover the `-shm`/`-wal` sidecars. So each database is first
/// copied — with any sidecars — into a unique temporary directory,
/// the copy is opened (read-write on the copy, so WAL recovery can
/// run; the originals are never modified), and the copy is deleted
/// as soon as the query finishes. The copy does contain conversation
/// data; it lives only for the duration of the scan in the system
/// temp directory, and only usage numbers are read from it. If
/// copying fails, the original is opened read-only as a fallback.
enum AntigravityScanner {
    struct ScanOutcome {
        var records: [UsageRecord]
        var diagnostics: ScanDiagnostics.AntigravityDiagnostics
    }

    private struct DatabaseOutcome {
        var records: [UsageRecord] = []
        var plannerRowsExamined = 0
        var rowsDecoded = 0
        var rowsSkipped = 0
        var isReadable = true
    }

    /// Scans `*.db` files directly inside the given conversation
    /// directories. Records are deduplicated by conversation file name
    /// + step index, so the same conversation present in both the IDE
    /// and app stores counts once. Missing directories are reported
    /// in diagnostics, not treated as errors.
    static func scan(directories roots: [ScanRoot]) -> ScanOutcome {
        var byKey: [String: UsageRecord] = [:]
        var directories: [ScanDiagnostics.SourceDirectory] = []
        var databaseFileCount = 0
        var pbFileCount = 0
        var plannerRowsExamined = 0
        var rowsDecoded = 0
        var rowsSkipped = 0
        var unreadableDatabaseCount = 0
        let fileManager = FileManager.default
        for root in roots {
            var isDirectory: ObjCBool = false
            let exists = fileManager.fileExists(
                atPath: root.url.path,
                isDirectory: &isDirectory
            ) && isDirectory.boolValue
            directories.append(
                ScanDiagnostics.SourceDirectory(
                    displayPath: root.displayPath,
                    exists: exists
                )
            )
            guard exists,
                  let files = try? fileManager.contentsOfDirectory(
                      at: root.url,
                      includingPropertiesForKeys: nil,
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }
            for file in files {
                switch file.pathExtension.lowercased() {
                case "pb":
                    pbFileCount += 1
                case "db":
                    databaseFileCount += 1
                    let outcome = scanDatabase(at: file)
                    plannerRowsExamined += outcome.plannerRowsExamined
                    rowsDecoded += outcome.rowsDecoded
                    rowsSkipped += outcome.rowsSkipped
                    if !outcome.isReadable {
                        unreadableDatabaseCount += 1
                    }
                    for record in outcome.records {
                        if byKey[record.dedupeKey] == nil {
                            byKey[record.dedupeKey] = record
                        }
                    }
                default:
                    continue
                }
            }
        }
        return ScanOutcome(
            records: Array(byKey.values),
            diagnostics: ScanDiagnostics.AntigravityDiagnostics(
                directories: directories,
                databaseFileCount: databaseFileCount,
                pbFileCount: pbFileCount,
                plannerRowsExamined: plannerRowsExamined,
                rowsDecoded: rowsDecoded,
                rowsSkipped: rowsSkipped,
                unreadableDatabaseCount: unreadableDatabaseCount
            )
        )
    }

    private static func scanDatabase(at url: URL) -> DatabaseOutcome {
        let conversationID = url.deletingPathExtension().lastPathComponent
        if let copy = makeTemporaryCopy(of: url) {
            defer {
                try? FileManager.default.removeItem(at: copy.directory)
            }
            return queryDatabase(
                at: copy.databaseURL,
                conversationID: conversationID,
                readOnly: false
            )
        }
        // Copying failed: fall back to opening the original
        // read-only (works for non-WAL databases).
        return queryDatabase(
            at: url,
            conversationID: conversationID,
            readOnly: true
        )
    }

    /// Copies a database and any `-wal`/`-shm` sidecars into a
    /// unique temporary directory. Returns nil if the directory or
    /// any copy fails, so the caller can fall back. The caller owns
    /// deleting the directory.
    private static func makeTemporaryCopy(
        of url: URL
    ) -> (directory: URL, databaseURL: URL)? {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent(
                "LLMeterAntigravity-\(UUID().uuidString)",
                isDirectory: true
            )
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let databaseURL = directory.appendingPathComponent("conversation.db")
            try fileManager.copyItem(at: url, to: databaseURL)
            for suffix in ["-wal", "-shm"] {
                let sidecar = URL(fileURLWithPath: url.path + suffix)
                if fileManager.fileExists(atPath: sidecar.path) {
                    try fileManager.copyItem(
                        at: sidecar,
                        to: URL(fileURLWithPath: databaseURL.path + suffix)
                    )
                }
            }
            return (directory, databaseURL)
        } catch {
            try? fileManager.removeItem(at: directory)
            return nil
        }
    }

    private static func queryDatabase(
        at url: URL,
        conversationID: String,
        readOnly: Bool
    ) -> DatabaseOutcome {
        var outcome = DatabaseOutcome()
        var database: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE)
            | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &database, flags, nil) == SQLITE_OK,
              let database else {
            if let database {
                sqlite3_close(database)
            }
            outcome.isReadable = false
            return outcome
        }
        defer { sqlite3_close(database) }

        // Never wait long on a database the IDE is writing to.
        sqlite3_busy_timeout(database, 250)

        var statement: OpaquePointer?
        let sql = "SELECT idx, metadata FROM steps WHERE step_type = 15"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            outcome.isReadable = false
            return outcome
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            outcome.plannerRowsExamined += 1
            let idx = sqlite3_column_int64(statement, 0)
            guard let blob = sqlite3_column_blob(statement, 1) else {
                outcome.rowsSkipped += 1
                continue
            }
            let byteCount = Int(sqlite3_column_bytes(statement, 1))
            guard byteCount > 0 else {
                outcome.rowsSkipped += 1
                continue
            }
            let metadata = Data(bytes: blob, count: byteCount)
            guard let decoded = AntigravityUsage.decode(metadata: metadata) else {
                outcome.rowsSkipped += 1
                continue
            }
            outcome.rowsDecoded += 1
            outcome.records.append(
                UsageRecord(
                    provider: .antigravity,
                    timestamp: decoded.timestamp,
                    totals: decoded.totals,
                    dedupeKey: "antigravity:\(conversationID)|\(idx)"
                )
            )
        }
        return outcome
    }
}
