import LLMeterDomain
import SwiftUI

struct RingView: View {
    var value: QuotaValue

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: min(max(value.fraction, 0), 1))
                    .stroke(
                        value.isNearLimit ? DesignTokens.warning : DesignTokens.accent,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                Text(value.centerText)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 8)
            }
            .frame(width: 72, height: 72)
            VStack(spacing: 1) {
                Text(value.name)
                    .font(.system(size: 11, weight: .semibold))
                Text(value.note)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}
