import SwiftUI

/// 运行历史窗口：按工作流过滤，列表 + 详情（步骤 + 输出 + 产物）。
struct WorkflowHistoryWindow: View {
    let graphID: String

    @ObservedObject private var runStore = WorkflowRunStore.shared
    @State private var selectedID: UUID?
    @State private var confirmClear = false
    @State private var pendingDeleteRecord: UUID?

    private var records: [WorkflowRunRecord] { runStore.records(forGraph: graphID) }

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 260)
            Divider()
            detail
        }
        .frame(minWidth: 720, minHeight: 480)
        .confirmationDialog(L("删除这条运行记录？"), isPresented: deleteRecordBinding, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let id = pendingDeleteRecord {
                    runStore.delete(id)
                    if selectedID == id { selectedID = nil }
                }
                pendingDeleteRecord = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteRecord = nil }
        }
        .confirmationDialog(L("清空该工作流的全部运行历史？"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(L("清空"), role: .destructive) {
                for r in records { runStore.delete(r.id) }
                selectedID = nil
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private var deleteRecordBinding: Binding<Bool> {
        Binding(get: { pendingDeleteRecord != nil }, set: { if !$0 { pendingDeleteRecord = nil } })
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("运行历史")).font(.headline)
                Spacer()
                Button { confirmClear = true } label: { Label(L("清空全部"), systemImage: "trash") }
                    .buttonStyle(.borderless).font(AppTheme.Typography.small)
                    .disabled(records.isEmpty)
            }
            .padding(12)
            Divider()
            if records.isEmpty {
                Text(L("暂无运行记录")).font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedID) {
                    ForEach(records) { rec in
                        HStack(spacing: 8) {
                            statusIcon(rec.status)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rec.name).font(AppTheme.Typography.body).lineLimit(1)
                                Text(Self.time(rec.finishedAt)).font(AppTheme.Typography.small)
                                    .foregroundStyle(AppTheme.Colors.secondaryText)
                            }
                        }
                        .tag(rec.id)
                        .contextMenu { Button(L("删除"), role: .destructive) { pendingDeleteRecord = rec.id } }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let rec = records.first(where: { $0.id == selectedID }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        statusIcon(rec.status)
                        Text(rec.name).font(.headline)
                        Text(statusText(rec.status)).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                        Spacer()
                        Text(Self.time(rec.finishedAt)).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                    if !rec.inputSummary.isEmpty {
                        block(L("输入"), rec.inputSummary)
                    }
                    ForEach(Array(rec.steps.enumerated()), id: \.offset) { _, s in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "circle.fill").font(.system(size: 6))
                                .foregroundStyle(AppTheme.Colors.secondaryText).padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(AppTheme.Typography.body)
                                if let o = s.output, !o.isEmpty {
                                    Text(o).font(AppTheme.Typography.small)
                                        .foregroundStyle(AppTheme.Colors.secondaryText)
                                        .lineLimit(6).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    if !rec.finalOutput.isEmpty { block(L("最终输出"), rec.finalOutput) }
                    if !rec.artifacts.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(format: L("产物 · %d"), rec.artifacts.count))
                                .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                            ForEach(rec.artifacts) { a in
                                HStack(spacing: 8) {
                                    Image(systemName: "doc").foregroundStyle(AppTheme.Colors.assistantAccent)
                                    Text(a.name).font(AppTheme.Typography.small).lineLimit(1)
                                    Spacer()
                                    Button(L("打开")) { NSWorkspace.shared.open(a.url) }.buttonStyle(.borderless)
                                    Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([a.url]) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.Colors.messageBackground)
        } else {
            Text(L("选择一条记录查看详情")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppTheme.Colors.messageBackground)
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            Text(text).font(AppTheme.Typography.small).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10).background(AppTheme.Colors.codeBackground).clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func statusIcon(_ status: String) -> some View {
        switch status {
        case "done": Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
        case "cancelled": Image(systemName: "stop.circle").foregroundStyle(AppTheme.Colors.secondaryText)
        default: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
        }
    }

    private func statusText(_ status: String) -> String {
        switch status {
        case "done": return L("已完成")
        case "cancelled": return L("已终止")
        default: return L("失败")
        }
    }

    private static func time(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f.string(from: date)
    }
}
