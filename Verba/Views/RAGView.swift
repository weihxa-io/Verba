import SwiftUI
import AppKit

/// 本地知识库（RAG）管理窗口
struct RAGView: View {
    @ObservedObject private var store = RAGStore.shared
    @ObservedObject private var models = ModelsStore.shared

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 560, minHeight: 480)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text("本地知识库").font(.headline)
            Spacer()
            Button {
                addDocuments()
            } label: {
                Label("添加文档", systemImage: "plus")
            }
            .disabled(store.embeddingModels.isEmpty)
            Button(role: .destructive) {
                store.clear()
            } label: {
                Label("清空", systemImage: "trash")
            }
            .disabled(store.chunks.isEmpty)
        }
        .padding(12)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("启用本地知识库（检索后注入上下文）", isOn: $store.isEnabled)

            HStack {
                Text("向量模型").font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Picker("", selection: $store.embeddingModelID) {
                    Text("未选择").tag(UUID?.none)
                    ForEach(store.embeddingModels) { model in
                        Text(model.displayName).tag(UUID?.some(model.id))
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }

            if store.embeddingModels.isEmpty {
                Text("还没有「向量」类型的模型：请到「设置 → 模型」新增一个，类型选「向量」，并填写其服务商的 API Key。")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.danger)
            }

            if store.isIndexing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在嵌入…").font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            if let message = store.statusMessage {
                Text(message).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }

            if store.sourceSummaries.isEmpty {
                Text("知识库为空。点「添加文档」导入文本文件（txt/md 等），将自动分块并嵌入。")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            } else {
                Text("已索引 \(store.sourceSummaries.count) 个文档 · \(store.chunks.count) 段")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                List {
                    ForEach(store.sourceSummaries, id: \.source) { item in
                        HStack {
                            Image(systemName: "doc.text").foregroundStyle(AppTheme.Colors.secondaryText)
                            Text(item.source).font(AppTheme.Typography.body)
                            Spacer()
                            Text("\(item.count) 段").font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                            Button {
                                store.remove(source: item.source)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(AppTheme.Colors.danger)
                        }
                    }
                }
            }
        }
        .padding(14)
    }

    private func addDocuments() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        store.addDocuments(panel.urls)
    }
}
