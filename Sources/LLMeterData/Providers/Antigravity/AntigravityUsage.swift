import Foundation
import LLMeterDomain

/// Decodes the `metadata` blob of an Antigravity `steps` row.
///
/// Schema (reverse-engineered by several open-source tools; there is no
/// public definition, so unknown fields are ignored and anything that
/// does not decode cleanly is skipped):
/// - field 1: timestamp message {1: seconds, 2: nanos}
/// - field 9: UsageMetadata {
///     2: prompt_token_count (uncached input),
///     3: candidates_token_count (total output, thinking included),
///     5: cached_content_token_count,
///     9: thoughts_token_count,
///     10: candidate response tokens
///   }
enum AntigravityUsage {
    struct Decoded: Equatable, Sendable {
        var timestamp: Date
        var totals: TokenTotals
    }

    static func decode(metadata: Data) -> Decoded? {
        guard let fields = Protobuf.decode(metadata) else { return nil }
        guard let usageData = fields.bytes(9),
              let usage = Protobuf.decode(usageData) else {
            return nil
        }

        let input = intValue(usage.varint(2))
        let output = intValue(usage.varint(3))
        let cacheRead = intValue(usage.varint(5))
        let thinking = intValue(usage.varint(9))

        // A row with no usage numbers at all carries nothing to count.
        guard input + output + cacheRead > 0 else { return nil }

        guard let timestamp = decodeTimestamp(fields.bytes(1)) else {
            return nil
        }

        // `output` already includes thinking tokens, so the total is
        // input + cacheRead + output; thinking is reported separately.
        let totals = TokenTotals(
            input: input,
            output: output,
            cacheRead: cacheRead,
            cacheCreation: 0,
            thinking: thinking,
            totalTokens: input + cacheRead + output
        )
        return Decoded(timestamp: timestamp, totals: totals)
    }

    private static func decodeTimestamp(_ data: Data?) -> Date? {
        guard let data, let fields = Protobuf.decode(data),
              let seconds = fields.varint(1) else {
            return nil
        }
        let nanos = fields.varint(2) ?? 0
        let interval = TimeInterval(seconds) + TimeInterval(nanos) / 1_000_000_000
        // Reject implausible values rather than filing usage under a
        // wrong day: before 2020 or more than a day in the future.
        let date = Date(timeIntervalSince1970: interval)
        let earliest = Date(timeIntervalSince1970: 1_577_836_800) // 2020-01-01
        guard date >= earliest, date <= Date().addingTimeInterval(86_400) else {
            return nil
        }
        return date
    }

    private static func intValue(_ value: UInt64?) -> Int {
        guard let value, value <= UInt64(Int.max) else { return 0 }
        return Int(value)
    }
}
