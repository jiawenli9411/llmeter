import Foundation
import LLMeterDomain

/// Reads DeepSeek usage out of Claude Code session logs.
///
/// When DeepSeek is used through a Claude agent harness that records
/// the real model name, the harness writes the same JSONL transcripts
/// as Claude Code, with the DeepSeek model name in each assistant
/// message. (Through CC Switch the logs record only the mapped
/// Claude alias; that setup is covered by `CCSwitchScanner`, and this
/// parser is the fallback. When the user declares Claude Code runs
/// DeepSeek exclusively, this parser instead counts every record —
/// alias names included — as DeepSeek.) Only the timestamp, model,
/// message/request ids and usage numbers are read; message content is
/// never stored or logged.
enum ClaudeLogParser {
    struct ParseOutcome {
        var records: [UsageRecord]
        /// Non-empty lines examined.
        var linesRead: Int
        /// Model names across all lines that carried one, most
        /// frequent first, capped at `modelCountLimit`.
        var modelCounts: [ScanDiagnostics.ModelCount]
    }

    /// JSONL-side scan facts. The repository composes these with
    /// the CC Switch outcome into `DeepSeekDiagnostics`, because
    /// neither slice alone knows which source was counted.
    struct ScanOutcome {
        var records: [UsageRecord]
        var directories: [ScanDiagnostics.SourceDirectory]
        var jsonlFileCount: Int
        var linesRead: Int
        var modelCounts: [ScanDiagnostics.ModelCount]
    }

    static let modelCountLimit = 20

    /// Parses JSONL lines and returns deduplicated DeepSeek records
    /// plus diagnostics counts.
    ///
    /// The same generation can appear on several lines (one per content
    /// block, and again after a session resume), so records are keyed by
    /// message id + request id and the copy with the larger token total
    /// wins, matching ccusage's approach. Model names are counted on
    /// every line that has one, matched or not, so a model filter that
    /// misses is visible in diagnostics.
    static func parse(
        lines: [String],
        attributeAllModelsToDeepSeek: Bool = false
    ) -> ParseOutcome {
        var byKey: [String: UsageRecord] = [:]
        var linesRead = 0
        var countsByModel: [String: Int] = [:]
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            linesRead += 1
            let parsed = parse(
                line: trimmed,
                attributeAllModelsToDeepSeek: attributeAllModelsToDeepSeek
            )
            if let model = parsed.model, !model.isEmpty {
                countsByModel[model, default: 0] += 1
            }
            guard let record = parsed.record else { continue }
            if let existing = byKey[record.dedupeKey] {
                if record.totals.totalTokens > existing.totals.totalTokens {
                    byKey[record.dedupeKey] = record
                }
            } else {
                byKey[record.dedupeKey] = record
            }
        }
        let modelCounts = countsByModel
            .map { ScanDiagnostics.ModelCount(model: $0.key, count: $0.value) }
            .sorted {
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.model < $1.model
            }
            .prefix(modelCountLimit)
        return ParseOutcome(
            records: Array(byKey.values),
            linesRead: linesRead,
            modelCounts: Array(modelCounts)
        )
    }

    /// Parses one line. The model name is reported whenever the line
    /// carries one, even when the line yields no record (other
    /// provider, missing usage, bad timestamp, zero tokens).
    /// With `attributeAllModelsToDeepSeek`, every record with usage
    /// counts as DeepSeek except `<synthetic>` placeholder lines;
    /// otherwise only records whose model name contains "deepseek".
    static func parse(
        line: String,
        attributeAllModelsToDeepSeek: Bool = false
    ) -> (model: String?, record: UsageRecord?) {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let message = root["message"] as? [String: Any] else {
            return (nil, nil)
        }
        let model = message["model"] as? String
        let attributedToDeepSeek: Bool
        if attributeAllModelsToDeepSeek {
            attributedToDeepSeek = model != "<synthetic>"
        } else {
            attributedToDeepSeek =
                model?.lowercased().contains("deepseek") == true
        }
        guard attributedToDeepSeek,
              let usage = message["usage"] as? [String: Any],
              let timestampText = root["timestamp"] as? String,
              let timestamp = parseTimestamp(timestampText) else {
            return (model, nil)
        }

        let input = intValue(usage["input_tokens"])
        let output = intValue(usage["output_tokens"])
        let cacheCreation = intValue(usage["cache_creation_input_tokens"])
        let cacheRead = intValue(usage["cache_read_input_tokens"])
        let total = input + output + cacheCreation + cacheRead
        guard total > 0 else { return (model, nil) }

        let messageID = message["id"] as? String ?? ""
        let requestID = root["requestId"] as? String ?? ""
        let dedupeKey: String
        if !messageID.isEmpty || !requestID.isEmpty {
            dedupeKey = "claude:\(messageID)|\(requestID)"
        } else {
            // Without ids, fall back to timestamp + total so exact
            // duplicate lines still collapse.
            dedupeKey = "claude:\(timestampText)|\(total)"
        }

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
        return (model, record)
    }

    /// Scans every `.jsonl` file under the given roots (recursively).
    /// Missing roots are reported in diagnostics, not treated as
    /// errors.
    static func scan(
        roots: [ScanRoot],
        attributeAllModelsToDeepSeek: Bool = false
    ) -> ScanOutcome {
        var lines: [String] = []
        var directories: [ScanDiagnostics.SourceDirectory] = []
        var jsonlFileCount = 0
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
                  let enumerator = fileManager.enumerator(
                      at: root.url,
                      includingPropertiesForKeys: [.isRegularFileKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
                jsonlFileCount += 1
                if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
                    lines.append(contentsOf: text.split(separator: "\n").map(String.init))
                }
            }
        }
        let parsed = parse(
            lines: lines,
            attributeAllModelsToDeepSeek: attributeAllModelsToDeepSeek
        )
        return ScanOutcome(
            records: parsed.records,
            directories: directories,
            jsonlFileCount: jsonlFileCount,
            linesRead: parsed.linesRead,
            modelCounts: parsed.modelCounts
        )
    }

    private static func intValue(_ value: Any?) -> Int {
        if let number = value as? NSNumber {
            return max(number.intValue, 0)
        }
        return 0
    }

    private static func parseTimestamp(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) {
            return date
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
