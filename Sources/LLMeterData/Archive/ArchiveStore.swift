import Foundation
import LLMeterDomain

/// Persists daily totals as JSON so history survives source log
/// rotation (Claude Code deletes transcripts after 30 days by default).
/// The file holds aggregated numbers only: no text, no session ids.
struct ArchiveStore: Sendable {
    var fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// ~/Library/Application Support/LLMeter/archive.json
    static func defaultStore() -> ArchiveStore {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        let directory = support.appendingPathComponent("LLMeter", isDirectory: true)
        return ArchiveStore(fileURL: directory.appendingPathComponent("archive.json"))
    }

    func load() -> DailyTotals {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(DailyTotals.self, from: data) else {
            return [:]
        }
        return decoded
    }

    func save(_ daily: DailyTotals) {
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(daily) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
