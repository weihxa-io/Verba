import SwiftUI

/// 「运行详情」：一次生成的运行时间线（可观测）。
struct RunTraceView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = TraceStore.shared
    let runID: UUID

    private var trace: RunTrace? { store.trace(runID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let trace {
                timeline(trace)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 26))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                    Text(L("未找到该运行记录（可能已被清理）"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("关闭")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 580, height: 580)
        .task(id: runID) { store.loadIfNeeded(runID) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal")
                .foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(L("运行详情")).font(.headline)
            Spacer()
            if let trace {
                if trace.isRunning {
                    ProgressView().controlSize(.small)
                }
                if trace.totalTokens > 0 {
                    Text("\(trace.totalTokens) tokens")
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                if let finished = trace.finishedAt {
                    Text(Self.duration(from: trace.startedAt, to: finished))
                        .font(AppTheme.Typography.small)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
        }
        .padding(14)
    }

    private func timeline(_ trace: RunTrace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(trace.events) { event in
                    eventRow(event)
                }
            }
            .padding(14)
        }
    }

    private func eventRow(_ event: TraceEvent) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: event.kind.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(color(for: event))
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(AppTheme.Typography.body)
                if let detail = event.detail, !detail.isEmpty {
                    Text(detail)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                if let ms = event.durationMs {
                    Text(ms >= 1000 ? String(format: "%.1fs", Double(ms) / 1000) : "\(ms)ms")
                        .font(AppTheme.Typography.small)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                if let tokens = event.tokens, tokens > 0 {
                    Text("\(tokens) tk")
                        .font(AppTheme.Typography.small)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                Text(Self.time(event.at))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .padding(.vertical, 6)
    }

    private func color(for event: TraceEvent) -> Color {
        switch event.status {
        case .running: return AppTheme.Colors.assistantAccent
        case .failed: return AppTheme.Colors.danger
        case .done: return AppTheme.Colors.secondaryText
        }
    }

    private static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func duration(from start: Date, to end: Date) -> String {
        String(format: L("总耗时 %.1fs"), end.timeIntervalSince(start))
    }
}
