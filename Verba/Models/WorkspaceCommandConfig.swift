import Foundation

/// 工作区命令配置：build / test / run / lint 四条命令，按工作区根目录保存。
/// 未配置时通过项目探测给出默认值，用户可在「工作区设置」中覆盖。
struct WorkspaceCommandConfig: Codable, Equatable {
    /// 探测到的项目类型（展示用），如 "Swift Package"、"Node" 等
    var detectedType: String
    var build: String?
    var test: String?
    var run: String?
    var lint: String?

    /// 取某个 action 对应的命令
    func command(for action: ProjectAction) -> String? {
        switch action {
        case .build: return build
        case .test: return test
        case .run: return run
        case .lint: return lint
        }
    }

    static let unknown = WorkspaceCommandConfig(detectedType: "", build: nil, test: nil, run: nil, lint: nil)

    /// 依据目录内的标志文件探测项目类型并给出默认命令
    static func detected(root: URL) -> WorkspaceCommandConfig {
        let fm = FileManager.default
        func exists(_ name: String) -> Bool {
            fm.fileExists(atPath: root.appendingPathComponent(name).path)
        }
        func firstMatch(extension ext: String) -> String? {
            (try? fm.contentsOfDirectory(atPath: root.path))?
                .first { $0.hasSuffix(ext) }
        }

        if exists("Package.swift") {
            return WorkspaceCommandConfig(detectedType: "Swift Package",
                                          build: "swift build", test: "swift test", run: "swift run", lint: nil)
        }
        if let proj = firstMatch(extension: ".xcodeproj") ?? firstMatch(extension: ".xcworkspace") {
            let flag = proj.hasSuffix(".xcworkspace") ? "-workspace" : "-project"
            return WorkspaceCommandConfig(detectedType: "Xcode",
                                          build: "xcodebuild \(flag) \"\(proj)\" build",
                                          test: "xcodebuild \(flag) \"\(proj)\" test",
                                          run: nil, lint: nil)
        }
        if exists("package.json") {
            let scripts = readPackageScripts(root.appendingPathComponent("package.json"))
            let build = scripts.contains("build") ? "npm run build" : nil
            let test = scripts.contains("test") ? "npm test" : nil
            let run = scripts.contains("start") ? "npm start" : (scripts.contains("dev") ? "npm run dev" : nil)
            return WorkspaceCommandConfig(detectedType: "Node",
                                          build: build, test: test, run: run, lint: scripts.contains("lint") ? "npm run lint" : nil)
        }
        if exists("Cargo.toml") {
            return WorkspaceCommandConfig(detectedType: "Cargo",
                                          build: "cargo build", test: "cargo test", run: "cargo run", lint: "cargo clippy")
        }
        if exists("go.mod") {
            return WorkspaceCommandConfig(detectedType: "Go",
                                          build: "go build ./...", test: "go test ./...", run: "go run .", lint: "go vet ./...")
        }
        if exists("pyproject.toml") || exists("requirements.txt") || exists("setup.py") {
            return WorkspaceCommandConfig(detectedType: "Python",
                                          build: nil, test: "python3 -m pytest", run: nil, lint: "python3 -m ruff check .")
        }
        if exists("Makefile") || exists("makefile") {
            return WorkspaceCommandConfig(detectedType: "Make",
                                          build: "make", test: "make test", run: "make run", lint: nil)
        }
        return .unknown
    }

    private static func readPackageScripts(_ url: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = object["scripts"] as? [String: Any] else {
            return []
        }
        return Set(scripts.keys)
    }
}

/// 语义化项目动作
enum ProjectAction: String, CaseIterable, Identifiable {
    case build
    case test
    case run
    case lint

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .build: return L("构建")
        case .test: return L("测试")
        case .run: return L("运行")
        case .lint: return L("静态检查")
        }
    }
}
