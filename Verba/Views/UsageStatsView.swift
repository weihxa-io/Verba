import SwiftUI
import Charts

/// 用量统计窗口：每日 token 用量的柱状/折线图，可按总计/服务商/模型查看
struct UsageStatsView: View {
    @ObservedObject private var store = UsageStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared

    @State private var range: UsageRange = .d30
    @State private var dimension: UsageDimension = .total
    @State private var chartType: ChartType = .bar

    private enum ChartType: String, CaseIterable, Identifiable {
        case bar
        case line

        var id: String { rawValue }
        var displayName: String { L(self == .bar ? "柱状图" : "折线图") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            controls

            if store.isEmpty {
                emptyState
            } else {
                summaryCards
                chart
                Text(String(format: L("单位：%@"), Self.tokenUnit))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                topList
            }
        }
        .padding(20)
        .frame(minWidth: 660, minHeight: 520)
        .background(AppTheme.Colors.messageBackground)
    }

    // MARK: - 控件

    private var controls: some View {
        HStack(spacing: 12) {
            Picker(L("范围"), selection: $range) {
                ForEach(UsageRange.allCases) { Text($0.displayName).tag($0) }
            }
            .fixedSize()

            Picker(L("维度"), selection: $dimension) {
                ForEach(UsageDimension.allCases) { Text($0.displayName).tag($0) }
            }
            .fixedSize()

            Picker(L("图表"), selection: $chartType) {
                ForEach(ChartType.allCases) { Text($0.displayName).tag($0) }
            }
            .fixedSize()

            Spacer(minLength: 0)
        }
    }

    // MARK: - 汇总

    private var summaryCards: some View {
        HStack(spacing: 12) {
            summaryCard(title: L("今日"), value: store.totalToday())
            summaryCard(title: range.displayName + L("总计"), value: store.total(in: range))
            if store.hasEstimated(in: range) {
                Text(L("含估算"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppTheme.Colors.separator)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
            }
            Spacer(minLength: 0)
        }
    }

    private func summaryCard(title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L(title))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(compact(value))
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                Text(Self.tokenUnit)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .frame(minWidth: 130, alignment: .leading)
        .padding(12)
        .background(AppTheme.Colors.codeBlockBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius))
    }

    // MARK: - 图表

    private var chart: some View {
        let points = store.dailyPoints(range: range, dimension: dimension)
        let seriesNames = orderedSeries(points)
        return Chart(points) { point in
            if chartType == .bar {
                BarMark(
                    x: .value("日期", point.day, unit: .day),
                    y: .value(Self.tokenUnit, point.total)
                )
                .foregroundStyle(by: .value("系列", point.series))
            } else {
                LineMark(
                    x: .value("日期", point.day, unit: .day),
                    y: .value(Self.tokenUnit, point.total)
                )
                .foregroundStyle(by: .value("系列", point.series))
                .interpolationMethod(.monotone)
            }
        }
        .chartForegroundStyleScale(domain: seriesNames, range: palette(for: seriesNames))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 7)) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.month().day())
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let int = value.as(Int.self) {
                        Text(compact(int))
                    }
                }
            }
        }
        .frame(minHeight: 260)
    }

    private var topList: some View {
        let top = store.topSeries(range: range, dimension: dimension, limit: 5)
        return VStack(alignment: .leading, spacing: 6) {
            Text(dimension == .total ? L("每日合计趋势") : "Top 5")
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            ForEach(Array(top.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 8) {
                    Circle()
                        .fill(paletteColor(index))
                        .frame(width: 8, height: 8)
                    Text(item.name)
                        .font(AppTheme.Typography.small)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(compact(item.total))
                        .font(AppTheme.Typography.small)
                        .monospacedDigit()
                    Text(Self.tokenUnit)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text(L("暂无用量数据"))
                .font(AppTheme.Typography.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(L("开始对话后将自动统计每日 token 用量"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 辅助

    private func orderedSeries(_ points: [UsageDailyPoint]) -> [String] {
        var seen: [String] = []
        for point in points where !seen.contains(point.series) {
            seen.append(point.series)
        }
        return seen
    }

    private func palette(for series: [String]) -> [Color] {
        series.enumerated().map { paletteColor($0.offset) }
    }

    private func paletteColor(_ index: Int) -> Color {
        let palette = AppTheme.Colors.chartPalette
        return palette.isEmpty ? .accentColor : palette[index % palette.count]
    }

    /// token 计量的单位名
    private static let tokenUnit = "tokens"

    /// 单位换算：≥100 万显示 M，≥1000 显示 K，否则原值（各保留一位小数）
    private func compact(_ value: Int) -> String {
        let v = Double(value)
        let magnitude = abs(v)
        if magnitude >= 1_000_000 {
            return String(format: "%.1fM", v / 1_000_000)
        }
        if magnitude >= 1_000 {
            return String(format: "%.1fK", v / 1_000)
        }
        return "\(value)"
    }
}
