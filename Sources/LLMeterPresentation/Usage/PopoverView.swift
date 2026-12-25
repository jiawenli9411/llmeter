import AppKit
import LLMeterDomain
import SwiftUI

public struct PopoverView: View {
    @ObservedObject private var viewModel: UsageViewModel
    @ObservedObject private var settings: SettingsViewModel

    public init(viewModel: UsageViewModel, settings: SettingsViewModel) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            periodPicker
            tokenRows
            Divider()
                .padding(.vertical, 10)
            subscriptionSection
            Divider()
                .padding(.top, 12)
                .padding(.bottom, 8)
            footer
        }
        .padding(16)
        .frame(width: 400)
        .background(.ultraThinMaterial)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("AI 用量")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Text("可统计合计 \(UsageFormatting.compactTokens(viewModel.countableTotal)) tokens")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var periodPicker: some View {
        Picker("时段", selection: $viewModel.period) {
            ForEach(UsagePeriod.allCases, id: \.self) { value in
                Text(value.label).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.top, 12)
        .padding(.bottom, 2)
    }

    private var tokenRows: some View {
        let totals = viewModel.totals(for: viewModel.period)
        return VStack(spacing: 0) {
            ForEach(CountableProvider.allCases, id: \.self) { provider in
                TokenRowView(
                    provider: provider,
                    totals: totals[provider] ?? .zero,
                    share: Aggregation.share(
                        of: totals[provider] ?? .zero,
                        countableTotal: viewModel.countableTotal
                    )
                )
                if provider != CountableProvider.allCases.last {
                    Divider()
                }
            }
        }
    }

    private var subscriptionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("订阅与余额")
                    .font(.system(size: 12, weight: .semibold))
                Text("当前，不随上方时段变化")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(viewModel.quotaValues(settings: settings.manualSettings)) { value in
                    RingView(value: value)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(updatedText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer()
            Button {
                Task { await viewModel.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isRefreshing)
            .help("刷新")
            .accessibilityLabel("刷新")

            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .help("设置")
            .accessibilityLabel("设置")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.plain)
            .help("退出")
            .accessibilityLabel("退出")
        }
    }

    private var updatedText: String {
        guard let lastUpdated = viewModel.lastUpdated else {
            return "尚未更新"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return "更新于 \(formatter.string(from: lastUpdated))"
    }
}
