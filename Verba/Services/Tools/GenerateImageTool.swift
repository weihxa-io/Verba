import Foundation

/// 内置工具：根据文字描述调用「默认图片模型」生成图片，结果以 markdown 内嵌在对话中。
/// 支持一次生成多张（并发，受全局并发上限约束）。
struct GenerateImageTool: BuiltinTool {
    let name = "generate_image"
    var displayName: String { L("生成图片") }
    let defaultsKey = "tools.generate_image"
    let enabledByDefault = true

    /// 单次调用最多生成的图片数
    static let maxCount = 8

    /// 常见比例 → 适度尺寸（均在多数厂商上限 1664 内）
    static func size(forAspect raw: String) -> String? {
        switch raw.replacingOccurrences(of: " ", with: "").lowercased() {
        case "1:1", "1/1", "square": return "1024x1024"
        case "3:2": return "1200x800"
        case "2:3": return "800x1200"
        case "4:3": return "1152x864"
        case "3:4": return "864x1152"
        case "16:9": return "1344x768"
        case "9:16": return "768x1344"
        default: return nil
        }
    }

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            根据文字描述生成图片。当用户要求"画一张/生成图片/插图/配图/海报/封面"等视觉内容时调用。
            调用前请先把用户意图**润色并扩写为一段详细的视觉描述**（主体、风格、构图、色彩、氛围等），作为 prompt。
            **根据用户需求选择合适的大小与比例，避免过大**：多数情况用默认尺寸即可；需要特定比例时传 aspect（如 "3:2" 横向风景、"2:3" 竖版人像、"16:9" 宽屏、"1:1" 方形）；确有必要才传 size。
            **要一次生成多张，必须在同一次调用里用 count 指定数量（最多 \(Self.maxCount) 张）或用 prompts 传入多条不同描述；不要拆成多次调用**（拆开执行会更慢）。
            生成结果会直接显示在对话中。**默认只展示、不保存**；仅当用户明确要求保存时才设 save=true（会另存一份到「知言输出」）。
            若要组织成多图文档（如绘本），可生成多张后再用 compose_document 合成。
            """, """
            Generate an image from a text description. Call it when the user asks to "draw", "generate an image",
            "illustration", "cover" or other visual content. Before calling, refine and expand the user's intent into
            a detailed visual prompt (subject, style, composition, colors, mood) as `prompt`.
            **Choose an appropriate size/aspect for the request and avoid oversized images**: the default size is usually
            fine; for a specific aspect pass `aspect` ("3:2" landscape, "2:3" portrait, "16:9" wide, "1:1" square); pass `size` only when necessary.
            **To generate several images at once, you MUST use a single call with `count` (up to \(Self.maxCount)) or pass
            distinct descriptions via `prompts`; do NOT split into multiple calls** (splitting runs slower).
            Results are shown inline in the chat. **By default they are shown only, not saved**; set save=true only when the
            user explicitly asks to save (it also saves a copy to the "知言输出" folder). To build a multi-image document
            (e.g. a picture book), generate several then use compose_document.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "prompt": .object([
                        "type": .string("string"),
                        "description": .string("详细、润色过的图片描述（建议包含主体、风格、构图、色彩、氛围）")
                    ]),
                    "count": .object([
                        "type": .string("integer"),
                        "description": .string("要生成的图片数量（单次 1-\(Self.maxCount)，默认 1）")
                    ]),
                    "prompts": .object([
                        "type": .string("array"),
                        "description": .string("可选的图片描述数组：为每张指定不同的描述（优先于 count）"),
                        "items": .object(["type": .string("string")])
                    ]),
                    "size": .object([
                        "type": .string("string"),
                        "description": .string("可选，图片尺寸，如 1024x1024（仅在需要精确尺寸时传）")
                    ]),
                    "aspect": .object([
                        "type": .string("string"),
                        "description": .string("可选比例：1:1 / 3:2 / 2:3 / 4:3 / 3:4 / 16:9 / 9:16（在常见上限内取适度尺寸）")
                    ]),
                    "save": .object([
                        "type": .string("boolean"),
                        "description": .string("仅在用户明确要求保存时设为 true；会另存一份到「知言输出」")
                    ])
                ]),
                "required": .array([.string("prompt")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await execute(arguments: arguments, report: report, contextLimit: 8000, context: .none)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        let singlePrompt = ToolArguments.string(arguments, "prompt")
        let promptArray = (ToolArguments.object(arguments)["prompts"] as? [String])?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard singlePrompt != nil || !(promptArray?.isEmpty ?? true) else {
            return toolText("生成失败：图片描述为空", "Generation failed: empty prompt")
        }
        // 组装每次要生成的描述
        var prompts: [String]
        if let promptArray, !promptArray.isEmpty {
            prompts = Array(promptArray.prefix(Self.maxCount))
        } else {
            let count = min(max(ToolArguments.int(arguments, "count") ?? 1, 1), Self.maxCount)
            prompts = Array(repeating: singlePrompt ?? "", count: count)
        }
        let argSize = ToolArguments.string(arguments, "size")
        let aspect = ToolArguments.string(arguments, "aspect")
        let shouldSave = ToolArguments.bool(arguments, "save")

        // 读取默认图片模型配置（需在主线程访问 ModelsStore）
        let resolved: (model: ModelConfig, provider: Provider, key: String)? = await MainActor.run {
            let store = ModelsStore.shared
            guard let mid = store.imageModelID,
                  let model = store.model(for: mid),
                  let provider = store.provider(for: model.providerID),
                  let key = store.getKey(for: provider), !key.isEmpty else {
                return nil
            }
            return (model, provider, key)
        }
        guard let cfg = resolved else {
            return toolText("尚未配置可用的图片模型，请在「设置 → 模型」中添加图片模型并设为默认。",
                            "No image model configured. Add an image model in Settings → Models and set it as default.")
        }

        // 尺寸优先级：工具 size 参数 > aspect 比例 > 模型默认 > 内置默认
        let size = argSize ?? aspect.flatMap { Self.size(forAspect: $0) } ?? cfg.model.imageSize ?? "1024x1024"
        await report(prompts.count > 1
                     ? String(format: toolText("正在生成 %d 张图片…", "Generating %d images…"), prompts.count)
                     : toolText("正在生成图片…", "Generating image…"))

        let limit = BuiltinToolRegistry.parallelLimit
        let batchStart = Date()
        VerbaLog.tools.notice("生图 批量开始 张数=\(prompts.count, privacy: .public) 并发上限=\(limit, privacy: .public) 尺寸=\(size, privacy: .public)")
        var refs = [String?](repeating: nil, count: prompts.count)
        for start in stride(from: 0, to: prompts.count, by: limit) {
            let chunk = Array(start..<min(start + limit, prompts.count))
            await withTaskGroup(of: (Int, String?).self) { group in
                for i in chunk {
                    let prompt = prompts[i]
                    let tag = "\(i + 1)/\(prompts.count)"
                    group.addTask {
                        (i, await Self.generateOne(prompt: prompt, size: size, cfg: cfg,
                                                   runID: context.runID, save: shouldSave,
                                                   tag: tag, onImage: context.onImage))
                    }
                }
                for await (i, ref) in group { refs[i] = ref }
            }
        }
        VerbaLog.tools.notice("生图 批量完成 总耗时=\(String(format: "%.2f", Date().timeIntervalSince(batchStart)), privacy: .public)s")
        await report(nil)

        let ok = refs.compactMap { $0 }
        guard !ok.isEmpty else {
            return toolText("生成图片失败。", "Image generation failed.")
        }
        var lines: [String] = []
        lines.append(ok.count > 1
                     ? String(format: toolText("已生成 %d 张图片（尺寸 %@）：", "Generated %d images (size %@):"), ok.count, size)
                     : String(format: toolText("已生成图片（尺寸 %@）：", "Image generated (size %@):"), size))
        for ref in ok {
            let encoded = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref
            lines.append("![生成的图片](verba-file://\(encoded))")
        }
        // 纯文本文件名清单：不会被上下文压缩抹掉，供模型在 compose_document 中复用（勿重复生成）
        if !ok.isEmpty {
            var manifest = [toolText("【图片文件】（可在 compose_document 中直接引用这些文件名，请勿重复生成）",
                                     "[Image files] (reference these filenames directly in compose_document; do NOT regenerate)")]
            for (i, ref) in ok.enumerated() {
                manifest.append("\(i + 1). \(URL(fileURLWithPath: ref).lastPathComponent)")
            }
            lines.append(manifest.joined(separator: "\n"))
        }
        if shouldSave {
            lines.append(toolText("（已另存一份到「知言输出」）", "(A copy was saved to the \"知言输出\" folder.)"))
        }
        return lines.joined(separator: "\n\n")
    }

    /// 生成单张图片：调用接口 → 落盘 → 记产物（可选另存到输出目录）。成功返回本地绝对路径。
    private static func generateOne(prompt: String, size: String,
                                    cfg: (model: ModelConfig, provider: Provider, key: String),
                                    runID: UUID?, save: Bool, tag: String,
                                    onImage: (@MainActor @Sendable (String) -> Void)?) async -> String? {
        let t0 = Date()
        VerbaLog.tools.notice("生图 #\(tag, privacy: .public) 开始 \(String(format: "%.3f", t0.timeIntervalSince1970), privacy: .public)")
        do {
            let data = try await ImageService.generate(prompt: prompt, model: cfg.model,
                                                       provider: cfg.provider, apiKey: cfg.key, size: size)
            let fileName = try ImageStore.shared.save(data, for: UUID())
            let url = ImageStore.shared.url(for: fileName)
            await ArtifactStore.shared.record(url, runID: runID, kind: .created)
            if save { await ImageExporter.saveToOutput(url.path) }
            // 完成后立即回调，供对话内逐张渐进显示
            await onImage?(url.path)
            VerbaLog.tools.notice("生图 #\(tag, privacy: .public) 完成 耗时=\(String(format: "%.2f", Date().timeIntervalSince(t0)), privacy: .public)s")
            return url.path
        } catch {
            VerbaLog.tools.error("生图 #\(tag, privacy: .public) 失败 耗时=\(String(format: "%.2f", Date().timeIntervalSince(t0)), privacy: .public)s：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
