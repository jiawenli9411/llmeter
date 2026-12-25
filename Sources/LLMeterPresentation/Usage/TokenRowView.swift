import LLMeterDomain
import SwiftUI

struct TokenRowView: View {
    var provider: CountableProvider
    var totals: TokenTotals
    var share: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(provider.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(UsageFormatting.compactTokens(totals.totalTokens)) tokens")
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
            }
            shareBar
            detailLine
        }
        .padding(.vertical, 10)
    }

    private var shareBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.25))
                Capsule()
                    .fill(DesignTokens.accent)
                    .frame(width: geometry.size.width * min(max(share, 0), 1))
            }
        }
        .frame(height: 5)
    }

    private var detailLine: some View {
        HStack(spacing: 12) {
            Text("占可统计用量 \(UsageFormatting.percent(share))")
            Text("输入 \(UsageFormatting.compactTokens(totals.input))")
            Text("输出 \(UsageFormatting.compactTokens(totals.output))")
            if provider == .deepseek, let hitRate = totals.cacheHitRate {
                Text("缓存命中 \(UsageFormatting.percent(hitRate))")
            }
            if provider == .antigravity, totals.cacheRead > 0 {
                Text("缓存 \(UsageFormatting.compactTokens(totals.cacheRead))")
            }
            if provider == .antigravity, totals.thinking > 0 {
                Text("思考 \(UsageFormatting.compactTokens(totals.thinking))")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}
