import Foundation

/// Per-day, per-provider totals: the shape both the archive file and
/// period aggregation work with. Keys are local calendar days in
/// `yyyy-MM-dd` form; values are provider raw values.
public typealias DailyTotals = [String: [String: TokenTotals]]

/// Providers whose token usage can be counted from local records.
/// Muse and Gemini (desktop app) expose no local token records, so they
/// only appear as quota values in the app layer, not here.
public enum CountableProvider: String, Codable, CaseIterable, Sendable {
    case deepseek
    case antigravity

    public var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .antigravity: return "Antigravity"
        }
    }
}

/// Aggregated token counts for one provider over some period.
///
/// `totalTokens` is stored explicitly because the components do not add up
/// the same way for every provider: for Antigravity, `thinking` is already
/// included in `output`, while for DeepSeek every component is separate.
public struct TokenTotals: Codable, Equatable, Sendable {
    public var input: Int
    public var output: Int
    public var cacheRead: Int
    public var cacheCreation: Int
    public var thinking: Int
    public var totalTokens: Int

    public init(
        input: Int = 0,
        output: Int = 0,
        cacheRead: Int = 0,
        cacheCreation: Int = 0,
        thinking: Int = 0,
        totalTokens: Int = 0
    ) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheCreation = cacheCreation
        self.thinking = thinking
        self.totalTokens = totalTokens
    }

    public static let zero = TokenTotals()

    public mutating func add(_ other: TokenTotals) {
        input += other.input
        output += other.output
        cacheRead += other.cacheRead
        cacheCreation += other.cacheCreation
        thinking += other.thinking
        totalTokens += other.totalTokens
    }

    /// Share of prompt tokens served from cache, 0...1, or nil when there
    /// were no prompt tokens at all.
    public var cacheHitRate: Double? {
        let prompt = input + cacheRead + cacheCreation
        guard prompt > 0 else { return nil }
        return Double(cacheRead) / Double(prompt)
    }
}

/// One model generation's usage, reduced to numbers only.
/// Parsers never put conversation text into this type.
public struct UsageRecord: Equatable, Sendable {
    public var provider: CountableProvider
    public var timestamp: Date
    public var totals: TokenTotals
    /// Stable identity used to drop duplicates across files and stores.
    public var dedupeKey: String

    public init(
        provider: CountableProvider,
        timestamp: Date,
        totals: TokenTotals,
        dedupeKey: String
    ) {
        self.provider = provider
        self.timestamp = timestamp
        self.totals = totals
        self.dedupeKey = dedupeKey
    }
}

public enum UsagePeriod: String, CaseIterable, Sendable {
    case today
    case last7Days
    case last30Days

    public var dayCount: Int {
        switch self {
        case .today: return 1
        case .last7Days: return 7
        case .last30Days: return 30
        }
    }

    public var label: String {
        switch self {
        case .today: return "今日"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        }
    }
}
