import SwiftUI
import AppKit

/// 本地知识库（RAG）管理窗口
struct RAGView: View {
    @ObservedObject private var store = RAGStore.shared
    @ObservedObject private var models = ModelsStore.shared

    /// 已折叠的来源（默认全部展开）
    @State private var collapsed: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 600, minHeight: 500)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text(L("本地知识库")).font(.headline)
            Spacer()
            Menu {
                Button(L("添加文件…")) { addFiles() }
                Button(L("添加目录…")) { addFolder() }
                Button(L("添加 Obsidian 仓库…")) { addObsidian() }
            } label: {
                Label(L("添加"), systemImage: "plus")
            }
            .disabled(store.embeddingModels.isEmpty || store.isIndexing)

            Button {
                store.refreshAll()
            } label: {
                Label(L("刷新全部"), systemImage: "arrow.clockwise")
            }
            .disabled(store.roots.isEmpty || store.isIndexing)

            Button(role: .destructive) {
                store.clear()
            } label: {
                Label(L("清空"), systemImage: "trash")
            }
            .disabled(store.chunks.isEmpty || store.isIndexing)
        }
        .padding(12)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(L("启用本地知识库（检索后注入上下文）"), isOn: $store.isEnabled)
            Toggle(L("对图片做 OCR（导入更慢，图片文字可被检索）"), isOn: $store.ocrImages)

            HStack(spacing: 10) {
                Text(L("相似度阈值")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Slider(value: $store.minScore, in: 0...1, step: 0.05)
                Text(String(format: "%.2f", store.minScore))
                    .font(AppTheme.Typography.small)
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .frame(width: 34, alignment: .trailing)
            }
            Text(L("只有匹配度 ≥ 该值才会自动注入/命中；越高越严格（默认 0.5）。"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)

            HStack {
                Text(L("向量模型")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Picker("", selection: $store.embeddingModelID) {
                    Text(L("未选择")).tag(UUID?.none)
                    ForEach(store.embeddingModels) { model in
                        Text(model.displayName).tag(UUID?.some(model.id))
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }

            if store.embeddingModels.isEmpty {
                Text(L("还没有「向量」类型的模型：请到「设置 → 模型」新增一个，类型选「向量」，并填写其服务商的 API Key。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.danger)
            }

            if store.isIndexing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("正在嵌入…")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            if let message = store.statusMessage {
                Text(message).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }

            if store.roots.isEmpty {
                Text(L("知识库为空。点「添加」导入文件、目录或 Obsidian 仓库，将自动分块并嵌入。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            } else {
                Text(String(format: L("已索引 %d 个来源 · %d 个文件 · %d 段"),
                            store.roots.count, store.files.count, store.totalChunkCount))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                treeList
            }
        }
        .padding(14)
    }

    private var treeList: some View {
        List {
            ForEach(store.roots) { root in
                DisclosureGroup(isExpanded: binding(for: root.id)) {
                    let items = store.files(inRoot: root.id)
                    if items.isEmpty {
                        Text(L("（无文件）"))
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                    } else {
                        ForEach(items) { file in
                            fileRow(file)
                        }
                    }
                } label: {
                    rootLabel(root)
                }
            }
        }
        .listStyle(.inset)
    }

    private func rootLabel(_ root: RAGRoot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: root.kind == .file ? "doc.text" : (root.kind == .obsidian ? "cube.box" : (root.kind == .note ? "note.text" : "folder")))
                .foregroundStyle(AppTheme.Colors.secondaryText)
            VStack(alignment: .leading, spacing: 1) {
                Text(rootLabelTitle(root))
                    .font(AppTheme.Typography.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(format: L("%d 个文件"), store.files(inRoot: root.id).count))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            Spacer()
            if root.kind == .obsidian {
                Text(L("Obsidian"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(AppTheme.Colors.codeBlockBackground)
                    .clipShape(Capsule())
            }
            if root.kind != .note {
                Button {
                    store.refresh(rootID: root.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(store.isIndexing)
                .help(L("刷新该来源"))
            }
            Button {
                store.removeRoot(root.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(AppTheme.Colors.danger)
            .disabled(store.isIndexing)
            .help(L("移除该来源"))
        }
    }

    private func rootLabelTitle(_ root: RAGRoot) -> String {
        switch root.kind {
        case .note: return L("会话整理")
        case .file: return URL(fileURLWithPath: root.path).lastPathComponent
        default: return root.path
        }
    }

    private func fileRow(_ file: RAGFileMeta) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(AppTheme.Colors.secondaryText)
            Text(file.relativePath)
                .font(AppTheme.Typography.small)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(String(format: L("%d 段"), file.chunkCount))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            if store.isNoteSource(file.source) {
                Button {
                    exportNote(file)
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .help(L("另存为文件…"))
            }
            Button {
                store.removeFile(source: file.source)
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .disabled(store.isIndexing)
            .help(L("移除该文件"))
        }
    }

    /// 把虚拟笔记另存为真实文件
    private func exportNote(_ file: RAGFileMeta) {
        guard let content = store.noteContent(for: file.source) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(file.relativePath).md"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { !collapsed.contains(id) },
            set: { isOn in
                if isOn { collapsed.remove(id) } else { collapsed.insert(id) }
            }
        )
    }

    // MARK: - 导入

    private func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        store.addFiles(panel.urls)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("导入")
        panel.message = L("选择要导入的目录（递归导入所有受支持的文本文件）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.addFolder(url, kind: .folder)
    }

    private func addObsidian() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("导入")
        panel.message = L("选择 Obsidian 仓库根目录（仅导入 .md / .txt，跳过 .obsidian）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.addFolder(url, kind: .obsidian)
    }
}
