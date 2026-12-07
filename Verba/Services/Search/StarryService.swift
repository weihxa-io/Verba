import Foundation
import AppKit
import CFNetwork

/// 内置本地搜索服务（starry / 繁星）：随 App 分发的单二进制，
/// 由本服务用 Process 拉起，读取 stdout 的 `PORT:<端口>` 握手行，再通过 HTTP 调用 `/search`。
/// 首次搜索时懒启动；App 退出时结束子进程。
@MainActor
final class StarryService: ObservableObject {
    enum State: Equatable {
        case idle
        case starting
        case ready(port: Int)
        case failed(String)
    }

    static let shared = StarryService()

    @Published private(set) var state: State = .idle

    private var process: Process?
    private var stderrPipe: Pipe?
    private var startTask: Task<Int, Error>?
    private var terminatedObserver: NSObjectProtocol?

    private init() {
        Self.removeLegacyLogFile()
        terminatedObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.stop() }
        }
    }

    /// 确保本地实例已就绪，返回端口；并发调用共享同一次启动。
    func ensureReady() async throws -> Int {
        if case let .ready(port) = state, process?.isRunning == true {
            return port
        }
        if let task = startTask {
            return try await task.value
        }
        let task = Task { [weak self] () throws -> Int in
            guard let self else { throw SearchError.missingConfig(toolText("搜索暂不可用", "Search is unavailable")) }
            return try await self.launch()
        }
        startTask = task
        do {
            let port = try await task.value
            state = .ready(port: port)
            startTask = nil
            return port
        } catch {
            state = .failed(error.localizedDescription)
            startTask = nil
            throw error
        }
    }

    private func launch() async throws -> Int {
        state = .starting
        let executable = try locateExecutable()

        let process = Process()
        process.executableURL = executable
        process.arguments = ["-log-level", "info"]

        var environment = ProcessInfo.processInfo.environment
        // 注入系统代理（starry 读取 *_PROXY，并在有代理时自动叠加国外引擎）
        for (key, value) in Self.systemProxyEnvironment() {
            environment[key] = value
        }
        process.environment = environment

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        // starry 日志写 stderr；持续排空并转发到 os_log（不排空会因管道写满而阻塞子进程）
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            starryStderrForwarder.feed(data)
        }
        self.stderrPipe = stderrPipe

        do {
            try process.run()
        } catch {
            throw SearchError.missingConfig(String(format: toolText("无法启动本地搜索：%@", "Could not start local search: %@"), error.localizedDescription))
        }
        self.process = process
        VerbaLog.starry.notice("启动本地搜索进程 pid=\(String(process.processIdentifier), privacy: .public)")

        do {
            let port = try await Self.readPort(from: stdoutPipe.fileHandleForReading, timeout: 15)
            VerbaLog.starry.notice("本地搜索就绪 端口=\(port, privacy: .public)")
            return port
        } catch {
            VerbaLog.starry.error("本地搜索启动失败：\(error.localizedDescription, privacy: .public)")
            stop()
            throw error
        }
    }

    // MARK: - 停止

    func stop() {
        startTask?.cancel()
        startTask = nil
        stderrPipe?.fileHandleForReading.readabilityHandler = nil
        stderrPipe = nil
        if let process, process.isRunning {
            process.terminate() // SIGTERM：starry 会优雅关闭
            VerbaLog.starry.notice("停止本地搜索进程")
        }
        process = nil
        if case .ready = state { state = .idle }
    }

    // MARK: - 资源定位

    private var binaryName: String {
        #if arch(arm64)
        return "starry-arm64"
        #else
        return "starry-amd64"
        #endif
    }

    private func locateExecutable() throws -> URL {
        let name = binaryName
        if let resource = Bundle.main.resourceURL?.appendingPathComponent("Starry/\(name)"),
           FileManager.default.fileExists(atPath: resource.path) {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: resource.path)
            return resource
        }
        throw SearchError.missingConfig(String(format: toolText("未找到内置搜索运行时（%@）", "Built-in search runtime not found (%@)"), name))
    }

    /// 清理旧版本遗留的 starry 日志文件（现已改为转发到 os_log）
    private static func removeLegacyLogFile() {
        let fm = FileManager.default
        guard let base = fm.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        let url = base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("知言", isDirectory: true)
            .appendingPathComponent("starry.log")
        try? fm.removeItem(at: url)
    }

    // MARK: - 端口握手

    /// 读取 stdout 首行 `PORT:<n>`；带超时，超时或进程提前退出即报错。
    private static func readPort(from handle: FileHandle, timeout: TimeInterval) async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            let gate = ResumeGate(continuation: continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        gate.resume(.failure(SearchError.missingConfig("本地搜索启动失败：进程已退出")))
                        return
                    }
                    buffer.append(chunk)
                    if let newline = buffer.firstIndex(of: 0x0A) {
                        let line = String(decoding: buffer[..<newline], as: UTF8.self)
                        let digits = line.replacingOccurrences(of: "PORT:", with: "")
                            .trimmingCharacters(in: .whitespaces)
                        if let port = Int(digits) {
                            gate.resume(.success(port))
                        } else {
                            gate.resume(.failure(SearchError.missingConfig("本地搜索端口解析失败")))
                        }
                        return
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                gate.resume(.failure(SearchError.missingConfig("本地搜索启动超时")))
            }
        }
    }

    /// 保证 continuation 只被恢复一次（读取线程与超时定时器竞争）
    private final class ResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        private var continuation: CheckedContinuation<Int, Error>?

        init(continuation: CheckedContinuation<Int, Error>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<Int, Error>) {
            lock.lock()
            guard !finished, let continuation else { lock.unlock(); return }
            finished = true
            self.continuation = nil
            lock.unlock()
            continuation.resume(with: result)
        }
    }

    // MARK: - 系统代理

    /// 读取系统代理并注入子进程环境变量（starry 读取 *_PROXY）。
    /// 代理主机/端口可能在按网络接口分组的 `__SCOPED__` 下。
    private static func systemProxyEnvironment() -> [String: String] {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return [:]
        }
        var dictionaries: [[String: Any]] = [settings]
        if let scoped = settings["__SCOPED__"] as? [String: [String: Any]] {
            dictionaries.append(contentsOf: scoped.values)
        }

        func proxyURL(hostKey: String, portKey: String, scheme: String) -> String? {
            for dict in dictionaries {
                guard let host = dict[hostKey] as? String, !host.isEmpty else { continue }
                let port = (dict[portKey] as? NSNumber)?.intValue ?? (dict[portKey] as? Int) ?? 0
                guard port > 0 else { continue }
                return "\(scheme)://\(host):\(port)"
            }
            return nil
        }

        var environment: [String: String] = [:]
        if let https = proxyURL(hostKey: kCFNetworkProxiesHTTPSProxy as String,
                                portKey: kCFNetworkProxiesHTTPSPort as String,
                                scheme: "http") {
            environment["HTTPS_PROXY"] = https
            environment["https_proxy"] = https
        }
        if let http = proxyURL(hostKey: kCFNetworkProxiesHTTPProxy as String,
                               portKey: kCFNetworkProxiesHTTPPort as String,
                               scheme: "http") {
            environment["HTTP_PROXY"] = http
            environment["http_proxy"] = http
            if environment["ALL_PROXY"] == nil {
                environment["ALL_PROXY"] = http
                environment["all_proxy"] = http
            }
        }
        if let socks = proxyURL(hostKey: kCFNetworkProxiesSOCKSProxy as String,
                                portKey: kCFNetworkProxiesSOCKSPort as String,
                                scheme: "socks5") {
            environment["ALL_PROXY"] = socks
            environment["all_proxy"] = socks
        }
        return environment
    }
}

/// 面向 SearchConfigStore 的内置本地搜索服务：首次搜索时懒启动 starry，
/// 就绪后复用 CustomSearchService 请求 `/search?q=&limit=`。
struct StarrySearchService: SearchService {
    func search(query: String, count: Int) async throws -> [SearchResult] {
        let port = try await StarryService.shared.ensureReady()
        let service = CustomSearchService(
            template: "http://127.0.0.1:\(port)/search?q={query}&limit={count}"
        )
        let results = try await service.search(query: query, count: count)
        VerbaLog.starry.notice("搜索 query=\(query, privacy: .public) 结果=\(results.count, privacy: .public) 条")
        return results
    }
}

/// 全局单例：把 starry 的 stderr 按行切分并转发到 os_log，附带 slog 等级映射。
/// 由子进程 stderr 的 readabilityHandler 在后台线程调用，需自行保证线程安全。
private let starryStderrForwarder = StderrForwarder()

/// 线程安全的按行转发器
private final class StderrForwarder: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()

    func feed(_ data: Data) {
        lock.lock()
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            let line = String(decoding: lineData, as: UTF8.self)
            Self.forward(line)
        }
        lock.unlock()
    }

    private static func forward(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch level(in: trimmed) {
        case "ERROR", "ERR", "FATAL":
            VerbaLog.starry.error("\(trimmed, privacy: .public)")
        case "WARN", "WARNING":
            VerbaLog.starry.warning("\(trimmed, privacy: .public)")
        case "DEBUG":
            VerbaLog.starry.debug("\(trimmed, privacy: .public)")
        default:
            VerbaLog.starry.notice("\(trimmed, privacy: .public)")
        }
    }

    /// 从 slog 文本行解析 `level=XXX`
    private static func level(in line: String) -> String {
        guard let range = line.range(of: "level=") else { return "" }
        let rest = line[range.upperBound...]
        let token = rest.prefix { !$0.isWhitespace }
        return String(token).uppercased()
    }
}
