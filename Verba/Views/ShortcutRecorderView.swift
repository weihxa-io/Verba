import SwiftUI
import AppKit

/// 「切换计划/工作模式」快捷键的存储与默认值。
enum WorkspaceModeShortcut {
    static let keyKey = "workspace.modeShortcut.key"
    static let modsKey = "workspace.modeShortcut.mods"
    static let disabledKey = "workspace.modeShortcut.disabled"

    static let defaultKey = "p"
    static var defaultMods: EventModifiers { [.command, .shift] }
    static var defaultModsRaw: Int { Int(defaultMods.rawValue) }

    /// 读取当前配置；返回 nil 表示已关闭
    static func current() -> (key: KeyEquivalent, mods: EventModifiers)? {
        let d = UserDefaults.standard
        if d.bool(forKey: disabledKey) { return nil }
        let raw = d.string(forKey: keyKey) ?? defaultKey
        guard let ch = raw.first else { return nil }
        let mods = EventModifiers(rawValue: max(0, d.object(forKey: modsKey) as? Int ?? defaultModsRaw))
        return (KeyEquivalent(ch), mods)
    }

    static func displayText() -> String {
        let d = UserDefaults.standard
        if d.bool(forKey: disabledKey) { return L("未设置") }
        let raw = d.string(forKey: keyKey) ?? defaultKey
        let mods = EventModifiers(rawValue: max(0, d.object(forKey: modsKey) as? Int ?? defaultModsRaw))
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        s += raw.uppercased()
        return s
    }
}

/// 快捷键录制控件：点「录制」后捕获下一次按键（ESC 取消）；可清除（关闭）。
struct ShortcutRecorderView: View {
    @AppStorage(WorkspaceModeShortcut.keyKey) private var key: String = WorkspaceModeShortcut.defaultKey
    @AppStorage(WorkspaceModeShortcut.modsKey) private var modsRaw: Int = WorkspaceModeShortcut.defaultModsRaw
    @AppStorage(WorkspaceModeShortcut.disabledKey) private var disabled: Bool = false

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Button {
                recording ? stopRecording() : startRecording()
            } label: {
                Text(recording ? L("按下快捷键…") : WorkspaceModeShortcut.displayText())
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 64)
            }
            .buttonStyle(.bordered)

            if !disabled {
                Button {
                    disabled = true
                } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.borderless)
                    .help(L("清除快捷键"))
            }
            Button(L("恢复默认")) {
                key = WorkspaceModeShortcut.defaultKey
                modsRaw = WorkspaceModeShortcut.defaultModsRaw
                disabled = false
            }
            .buttonStyle(.borderless)
            .font(AppTheme.Typography.small)
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        guard monitor == nil else { return }
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // ESC 取消
            if event.keyCode == 53 { stopRecording(); return nil }
            let flags = event.modifierFlags
            // 需至少含一个非 shift 修饰键，避免与普通输入冲突
            guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
                return nil
            }
            let chars = event.charactersIgnoringModifiers ?? ""
            guard let ch = chars.lowercased().first else { return nil }
            key = String(ch)
            var m: EventModifiers = []
            if flags.contains(.command) { m.insert(.command) }
            if flags.contains(.option) { m.insert(.option) }
            if flags.contains(.control) { m.insert(.control) }
            if flags.contains(.shift) { m.insert(.shift) }
            modsRaw = m.rawValue
            disabled = false
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}
