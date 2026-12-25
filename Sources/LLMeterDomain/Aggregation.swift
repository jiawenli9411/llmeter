import Foundation

/// Pure aggregation rules over daily totals. No I/O: the archive file
/// that persists these totals lives in the Data layer.
public enum Aggregation {
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
        )
    }

    /// Folds individual records into per-day totals.
    public static func dailyTotals(
        from records: [UsageRecord],
        calendar: Calendar = .current
    ) -> DailyTotals {
        var result: DailyTotals = [:]
        for record in records {
            let day = dayKey(for: record.timestamp, calendar: calendar)
            var totals = result[day]?[record.provider.rawValue] ?? .zero
            totals.add(record.totals)
            result[day, default: [:]][record.provider.rawValue] = totals
        }
        return result
    }

    /// Merges two daily-total sets, keeping the larger total per
    /// provider per day. This is what lets archived history survive
    /// log rotation: a fresh scan that no longer sees old log files
    /// reports smaller (or missing) old days, and the archive wins.
    public static func merged(_ lhs: DailyTotals, _ rhs: DailyTotals) -> DailyTotals {
        var result = lhs
        for (day, providers) in rhs {
            for (provider, totals) in providers {
                if let existing = result[day]?[provider],
                   existing.totalTokens >= totals.totalTokens {
                    continue
                }
                result[day, default: [:]][provider] = totals
            }
        }
        return result
    }

    /// Totals per provider for a period ending today (inclusive).
    /// `last7Days` means today plus the previous 6 calendar days.
    public static func totals(
        in daily: DailyTotals,
        period: UsagePeriod,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [CountableProvider: TokenTotals] {
        let today = calendar.startOfDay(for: now)
        var result: [CountableProvider: TokenTotals] = [:]
        for offset in 0..<period.dayCount {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let providers = daily[dayKey(for: day, calendar: calendar)] else {
                continue
            }
            for provider in CountableProvider.allCases {
                guard let totals = providers[provider.rawValue] else { continue }
                var sum = result[provider] ?? .zero
                sum.add(totals)
                result[provider] = sum
            }
        }
        return result
    }

    /// One provider's share of the countable total, 0...1.
    public static func share(of totals: TokenTotals, countableTotal: Int) -> Double {
        guard countableTotal > 0 else { return 0 }
        return Double(totals.totalTokens) / Double(countableTotal)
    }
}
