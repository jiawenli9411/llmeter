import Foundation
import XCTest
@testable import LLMeterDomain

final class AggregationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour
        ))!
    }

    func testPeriodBoundaries() {
        let now = date(2026, 12, 25)
        let records = [
            UsageRecord(provider: .deepseek, timestamp: date(2026, 12, 25),
                        totals: TokenTotals(totalTokens: 10), dedupeKey: "a"),
            UsageRecord(provider: .deepseek, timestamp: date(2026, 12, 19),
                        totals: TokenTotals(totalTokens: 20), dedupeKey: "b"),
            UsageRecord(provider: .deepseek, timestamp: date(2026, 12, 18),
                        totals: TokenTotals(totalTokens: 40), dedupeKey: "c"),
            UsageRecord(provider: .antigravity, timestamp: date(2026, 11, 26),
                        totals: TokenTotals(totalTokens: 80), dedupeKey: "d"),
            UsageRecord(provider: .antigravity, timestamp: date(2026, 11, 25),
                        totals: TokenTotals(totalTokens: 160), dedupeKey: "e")
        ]
        let daily = Aggregation.dailyTotals(from: records, calendar: calendar)

        let today = Aggregation.totals(in: daily, period: .today, now: now, calendar: calendar)
        XCTAssertEqual(today[.deepseek]?.totalTokens, 10)
        XCTAssertNil(today[.antigravity])

        // Last 7 days = Dec 19...25 inclusive.
        let week = Aggregation.totals(in: daily, period: .last7Days, now: now, calendar: calendar)
        XCTAssertEqual(week[.deepseek]?.totalTokens, 30)

        // Last 30 days = Nov 26...Dec 25 inclusive.
        let month = Aggregation.totals(in: daily, period: .last30Days, now: now, calendar: calendar)
        XCTAssertEqual(month[.deepseek]?.totalTokens, 70)
        XCTAssertEqual(month[.antigravity]?.totalTokens, 80)
    }

    func testMergeKeepsLargerPerDay() {
        let archive: DailyTotals = [
            "2026-12-20": ["deepseek": TokenTotals(totalTokens: 500)]
        ]
        let fresh: DailyTotals = [
            "2026-12-20": ["deepseek": TokenTotals(totalTokens: 100)],
            "2026-12-25": ["deepseek": TokenTotals(totalTokens: 50)]
        ]
        let merged = Aggregation.merged(archive, fresh)
        XCTAssertEqual(merged["2026-12-20"]?["deepseek"]?.totalTokens, 500)
        XCTAssertEqual(merged["2026-12-25"]?["deepseek"]?.totalTokens, 50)
    }

    func testShareAndCacheHitRate() {
        let totals = TokenTotals(
            input: 100, output: 20, cacheRead: 300, cacheCreation: 100,
            totalTokens: 520
        )
        XCTAssertEqual(totals.cacheHitRate ?? 0, 0.6, accuracy: 0.0001)
        XCTAssertEqual(
            Aggregation.share(of: totals, countableTotal: 1_040),
            0.5, accuracy: 0.0001
        )
        XCTAssertEqual(Aggregation.share(of: totals, countableTotal: 0), 0)
        XCTAssertNil(TokenTotals.zero.cacheHitRate)
    }
}

final class FormattingTests: XCTestCase {
    func testCompactTokens() {
        XCTAssertEqual(UsageFormatting.compactTokens(0), "0")
        XCTAssertEqual(UsageFormatting.compactTokens(812), "812")
        XCTAssertEqual(UsageFormatting.compactTokens(12_400), "12.4K")
        XCTAssertEqual(UsageFormatting.compactTokens(1_940_000), "1.94M")
        XCTAssertEqual(UsageFormatting.compactTokens(13_200_000), "13.2M")
        XCTAssertEqual(UsageFormatting.compactTokens(118_000_000), "118M")
        XCTAssertEqual(UsageFormatting.compactTokens(2_500_000_000), "2.5B")
    }

    func testPercent() {
        XCTAssertEqual(UsageFormatting.percent(0), "0%")
        XCTAssertEqual(UsageFormatting.percent(0.49), "49%")
        XCTAssertEqual(UsageFormatting.percent(1), "100%")
        XCTAssertEqual(UsageFormatting.percent(1.5), "100%")
    }
}

final class QuotaValuesTests: XCTestCase {
    func testRingValuesFromManualSettings() {
        let settings = ManualSettings(
            claudeQuotaPercent: 62,
            claudeResetNote: "周一重置",
            geminiQuotaPercent: 45,
            geminiResetNote: "",
            antigravityQuotaRemainingPercent: 38,
            deepSeekBudget: 100,
            deepSeekManualBalance: 86.40
        )
        let values = QuotaValues.make(settings: settings, deepSeekBalance: nil)
        XCTAssertEqual(values.map(\.id), ["claude", "gemini", "antigravity", "deepseek"])

        XCTAssertEqual(values[0].fraction, 0.62, accuracy: 0.0001)
        XCTAssertEqual(values[0].centerText, "62%")
        XCTAssertEqual(values[0].note, "周一重置")
        XCTAssertFalse(values[0].isNearLimit)

        // Empty reset note falls back to the plain label.
        XCTAssertEqual(values[1].note, "已用")

        XCTAssertEqual(values[2].fraction, 0.38, accuracy: 0.0001)
        XCTAssertEqual(values[2].note, "配额剩余")

        XCTAssertEqual(values[3].fraction, 0.864, accuracy: 0.0001)
        XCTAssertEqual(values[3].centerText, "¥86.40")
        XCTAssertEqual(values[3].note, "余额 · 预算 ¥100")
    }

    func testFetchedBalanceOverridesManualAndWarnings() {
        let settings = ManualSettings(
            claudeQuotaPercent: 95,
            antigravityQuotaRemainingPercent: 5,
            deepSeekBudget: 200,
            deepSeekManualBalance: 999
        )
        let values = QuotaValues.make(settings: settings, deepSeekBalance: 10)
        XCTAssertTrue(values[0].isNearLimit)
        XCTAssertTrue(values[2].isNearLimit)
        // 10 / 200 = 5% of budget: near limit, fetched value wins.
        XCTAssertEqual(values[3].centerText, "¥10.00")
        XCTAssertTrue(values[3].isNearLimit)
    }

    func testFractionsAreClamped() {
        let settings = ManualSettings(
            claudeQuotaPercent: 140,
            antigravityQuotaRemainingPercent: -5,
            deepSeekBudget: 0,
            deepSeekManualBalance: 50
        )
        let values = QuotaValues.make(settings: settings, deepSeekBalance: nil)
        XCTAssertEqual(values[0].fraction, 1)
        XCTAssertEqual(values[2].fraction, 0)
        // Budget is floored at 1 so the arc cannot divide by zero.
        XCTAssertEqual(values[3].fraction, 1)
    }
}

final class ScanDiagnosticsTests: XCTestCase {
    func testPlainTextSummary() {
        let diagnostics = ScanDiagnostics(
            scannedAt: Date(timeIntervalSince1970: 1_767_000_000),
            deepSeek: ScanDiagnostics.DeepSeekDiagnostics(
                directories: [
                    ScanDiagnostics.SourceDirectory(
                        displayPath: "~/.claude/projects", exists: true
                    ),
                    ScanDiagnostics.SourceDirectory(
                        displayPath: "~/.config/claude/projects", exists: false
                    )
                ],
                jsonlFileCount: 3,
                linesRead: 40,
                matchedRecordCount: 0,
                modelCounts: [
                    ScanDiagnostics.ModelCount(model: "claude-sonnet-4", count: 40)
                ],
                ccSwitchDatabase: ScanDiagnostics.SourceDirectory(
                    displayPath: "~/.cc-switch/cc-switch.db", exists: true
                ),
                ccSwitchRowsFound: 11,
                ccSwitchRowsUsed: 11,
                activeSource: .ccSwitch
            ),
            antigravity: ScanDiagnostics.AntigravityDiagnostics(
                directories: [
                    ScanDiagnostics.SourceDirectory(
                        displayPath: "~/.gemini/antigravity-ide/conversations",
                        exists: true
                    )
                ],
                databaseFileCount: 0,
                pbFileCount: 5,
                plannerRowsExamined: 0,
                rowsDecoded: 0,
                rowsSkipped: 0,
                unreadableDatabaseCount: 0
            )
        )
        let summary = diagnostics.plainTextSummary()
        XCTAssertTrue(summary.contains("~/.claude/projects：存在"))
        XCTAssertTrue(summary.contains("~/.config/claude/projects：不存在"))
        XCTAssertTrue(summary.contains("claude-sonnet-4 × 40"))
        XCTAssertTrue(summary.contains("pb 文件（不读取）：5"))
        XCTAssertTrue(summary.contains("匹配记录（去重后）：0"))
        XCTAssertTrue(summary.contains("当前来源：CC Switch 记录"))
        XCTAssertTrue(summary.contains("~/.cc-switch/cc-switch.db：存在"))
        XCTAssertTrue(summary.contains("CC Switch DeepSeek 行：找到 11，使用 11"))
    }
}
