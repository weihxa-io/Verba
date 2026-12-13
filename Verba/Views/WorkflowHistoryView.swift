import SwiftUI

/// 工作流运行历史
struct WorkflowHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = WorkflowRunStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("运行历史")).font(.headline)
                Spacer()
                Button(L("清空")) { store.clear() }.disabled(store.records.isEmpty)
            }
            .padding(12)
            Divider()
            if store.records.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 26)).foregroundStyle(.tertiary)
                    Text(L("暂无运行记录")).foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.records) { record in
                        recordRow(record)
                    }
                }
            }
            Divider()
            HStack { Spacer(); Button(L("关闭")) { dismiss() }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 620, height: 620)
    }

    private func recordRow(_ record: WorkflowRunRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: record.status == "done" ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(record.status == "done" ? AppTheme.Colors.assistantAccent : AppTheme.Colors.danger)
                Text(record.name).font(AppTheme.Typography.body)
                Spacer()
                Text(Self.time(record.finishedAt)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }
            if !record.inputSummary.isEmpty {
                Text(record.inputSummary).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(2)
            }
            if !record.finalOutput.isEmpty {
                Text(record.finalOutput).font(AppTheme.Typography.small).lineLimit(3).textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
        .contextMenu { Button(L("删除"), role: .destructive) { store.delete(record.id) } }
    }

    private static func time(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f.string(from: date)
    }
}
