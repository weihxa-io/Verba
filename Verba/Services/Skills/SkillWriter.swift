import Foundation

/// 技能文件读写：创建/编辑/删除用户技能，导入/导出，资源文件管理。
/// 用户技能统一落在 `SkillStore.userDirectory` 下，每个技能一个目录 + SKILL.md。
enum SkillWriterError: LocalizedError {
    case emptyName
    case notUserSkill
    case noSkillFile
    case noName
    case writeFailed(String)
    case badURL
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyName: return L("技能名称不能为空")
        case .notUserSkill: return L("内置技能不可直接修改，请先「复制为自定义」")
        case .noSkillFile: return L("未找到 SKILL.md")
        case .noName: return L("无法解析技能名称")
        case .writeFailed(let detail): return String(format: L("写入失败：%@"), detail)
        case .badURL: return L("链接无效（需为 http(s) 的 SKILL.md 或 Git 仓库地址）")
        case .downloadFailed(let detail): return String(format: L("导入失败：%@"), detail)
        }
    }
}

@MainActor
enum SkillWriter {
    // MARK: - 创建 / 更新 / 删除

    static func create(name: String, description: String, instructions: String, tools: [String]? = nil) throws -> Skill {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SkillWriterError.emptyName }
        let dir = uniqueDirectory(forName: trimmed)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try writeSkillFile(to: dir, name: trimmed, description: description, instructions: instructions, tools: tools)
        } catch {
            throw SkillWriterError.writeFailed(error.localizedDescription)
        }
        SkillStore.shared.reload()
        guard let skill = SkillStore.shared.skill(id: dir.lastPathComponent) else {
            throw SkillWriterError.writeFailed("创建后无法载入")
        }
        return skill
    }

    static func update(_ skill: Skill, name: String, description: String, instructions: String, tools: [String]? = nil) throws {
        guard skill.source == .user else { throw SkillWriterError.notUserSkill }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SkillWriterError.emptyName }
        do {
            try writeSkillFile(to: skill.directory, name: trimmed, description: description, instructions: instructions, tools: tools)
        } catch {
            throw SkillWriterError.writeFailed(error.localizedDescription)
        }
        SkillStore.shared.reload()
    }

    /// 把（任意）技能复制为新的用户技能，返回新技能
    @discardableResult
    static func duplicateAsUser(_ skill: Skill) throws -> Skill {
        let name = skill.isBuiltin ? skill.name + L("（副本）") : skill.name
        let created = try create(name: name, description: skill.description, instructions: skill.instructions, tools: skill.declaredTools)
        // 复制资源文件
        for resource in skill.resources {
            let src = skill.directory.appendingPathComponent(resource)
            let dst = created.directory.appendingPathComponent(resource)
            try? FileManager.default.copyItem(at: src, to: dst)
        }
        SkillStore.shared.reload()
        return SkillStore.shared.skill(id: created.id) ?? created
    }

    static func delete(_ skill: Skill) throws {
        guard skill.source == .user else { throw SkillWriterError.notUserSkill }
        do {
            try FileManager.default.removeItem(at: skill.directory)
        } catch {
            throw SkillWriterError.writeFailed(error.localizedDescription)
        }
        SkillStore.shared.reload()
    }

    // MARK: - 资源文件

    static func addResource(to skill: Skill, from url: URL) throws {
        guard skill.source == .user else { throw SkillWriterError.notUserSkill }
        let dst = skill.directory.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: dst.path) {
            try? FileManager.default.removeItem(at: dst)
        }
        do {
            try FileManager.default.copyItem(at: url, to: dst)
        } catch {
            throw SkillWriterError.writeFailed(error.localizedDescription)
        }
        SkillStore.shared.reload()
    }

    static func removeResource(from skill: Skill, name: String) throws {
        guard skill.source == .user else { throw SkillWriterError.notUserSkill }
        let url = skill.directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        SkillStore.shared.reload()
    }

    // MARK: - 导入 / 导出

    /// 从单个 SKILL.md 文件导入
    @discardableResult
    static func importSkillMarkdown(from url: URL) throws -> Skill {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw SkillWriterError.writeFailed("无法读取文件")
        }
        let parsed = SkillFrontmatter.parse(text)
        let name = parsed.name?.trimmingCharacters(in: .whitespaces) ?? url.deletingLastPathComponent().lastPathComponent
        guard !name.isEmpty else { throw SkillWriterError.noName }
        return try create(name: name,
                          description: parsed.description ?? "",
                          instructions: parsed.body,
                          tools: parsed.tools)
    }

    /// 从文件夹导入（需含 SKILL.md）
    @discardableResult
    static func importFolder(from url: URL) throws -> Skill {
        let skillFile = url.appendingPathComponent("SKILL.md")
        guard FileManager.default.fileExists(atPath: skillFile.path) else {
            throw SkillWriterError.noSkillFile
        }
        let parsed = SkillFrontmatter.parse((try? String(contentsOf: skillFile, encoding: .utf8)) ?? "")
        let name = (parsed.name?.isEmpty == false ? parsed.name! : url.lastPathComponent)
        let dir = uniqueDirectory(forName: name)
        do {
            try FileManager.default.copyItem(at: url, to: dir)
        } catch {
            throw SkillWriterError.writeFailed(error.localizedDescription)
        }
        SkillStore.shared.reload()
        guard let skill = SkillStore.shared.skill(id: dir.lastPathComponent) else {
            throw SkillWriterError.writeFailed("导入后无法载入")
        }
        return skill
    }

    /// 从链接导入：`*.md` 直接下载为技能；否则视为 Git 仓库，浅克隆后取其 SKILL.md 所在目录。
    @discardableResult
    static func importFromURL(_ raw: String) async throws -> Skill {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw SkillWriterError.badURL
        }
        if url.pathExtension.lowercased() == "md" {
            let (data, resp) = try await URLSession.shared.data(from: url)
            if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SkillWriterError.downloadFailed("HTTP \(http.statusCode)")
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("verba-skill-\(UUID().uuidString).md")
            try data.write(to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }
            return try importSkillMarkdown(from: tmp)
        }
        // Git 仓库：浅克隆到临时目录，找含 SKILL.md 的目录
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("verba-skill-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try runGitClone(url: url, into: tmp)
        guard let skillDir = findSkillDirectory(in: tmp) else { throw SkillWriterError.noSkillFile }
        return try importFolder(from: skillDir)
    }

    private static func runGitClone(url: URL, into dir: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["clone", "--depth", "1", url.absoluteString, dir.appendingPathComponent("repo").path]
        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()
        do { try process.run() } catch {
            throw SkillWriterError.downloadFailed("git 不可用（\(error.localizedDescription)）")
        }
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw SkillWriterError.downloadFailed(err.isEmpty ? "git clone 失败" : String(err.prefix(200)))
        }
    }

    private static func findSkillDirectory(in root: URL) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("SKILL.md").path) { return root }
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return nil }
        for e in entries where fm.fileExists(atPath: e.appendingPathComponent("SKILL.md").path) { return e }
        for e in entries {
            if let subs = try? fm.contentsOfDirectory(at: e, includingPropertiesForKeys: [.isDirectoryKey]) {
                for s in subs where fm.fileExists(atPath: s.appendingPathComponent("SKILL.md").path) { return s }
            }
        }
        return nil
    }

    /// 导出技能目录到指定父目录
    static func export(_ skill: Skill, toDirectory parent: URL) throws {
        let dst = parent.appendingPathComponent(skill.id)
        if FileManager.default.fileExists(atPath: dst.path) {
            try? FileManager.default.removeItem(at: dst)
        }
        do {
            try FileManager.default.copyItem(at: skill.directory, to: dst)
        } catch {
            throw SkillWriterError.writeFailed(error.localizedDescription)
        }
    }

    // MARK: - 内部

    private static func writeSkillFile(to directory: URL,
                                       name: String,
                                       description: String,
                                       instructions: String,
                                       tools: [String]?) throws {
        let text = SkillFrontmatter.render(name: name,
                                           description: description,
                                           instructions: instructions,
                                           tools: tools)
        try text.write(to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    }

    /// 生成用户目录下不冲突的新目录（slug 冲突时追加序号）
    private static func uniqueDirectory(forName name: String) -> URL {
        let root = SkillStore.userDirectory
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let base = slug(for: name)
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base)-\(index)", isDirectory: true)
            index += 1
        }
        return candidate
    }

    /// 生成目录名：优先 ASCII slug，纯中文等则用稳定哈希兜底
    static func slug(for name: String) -> String {
        var out = ""
        for scalar in name.lowercased().unicodeScalars {
            let v = scalar.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) {
                out.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "-" || scalar == "_" {
                out.append("-")
            }
        }
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if out.isEmpty {
            out = "skill-" + String(format: "%08x", stableHash(name))
        }
        if out.count > 40 { out = String(out.prefix(40)) }
        return out
    }

    /// FNV-1a：跨进程稳定，用于兜底 slug
    private static func stableHash(_ string: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in string.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return hash
    }
}
