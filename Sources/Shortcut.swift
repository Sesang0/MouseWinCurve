import AppKit
import Carbon

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt

    static let standard = Shortcut(keyCode: UInt32(kVK_Escape), modifiers: NSEvent.ModifierFlags.command.rawValue)

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
    var carbonModifiers: UInt32 {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }
    var label: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + " " + (Self.names[Int(keyCode)] ?? "키 \(keyCode)")
    }
    var isFunctionKey: Bool { Self.functionKeys.contains(Int(keyCode)) }

    /// 한글 입력 상태에서도 같은 이름이 보이도록 키 위치로 이름을 정합니다.
    private static let names: [Int: String] = {
        var n: [Int: String] = [
            kVK_Escape: "Esc", kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete",
            kVK_ForwardDelete: "⌦", kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
            kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
            kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`"
        ]
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I,
                       kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
                       kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        for (code, letter) in zip(letters, "ABCDEFGHIJKLMNOPQRSTUVWXYZ") { n[code] = String(letter) }
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, code) in digits.enumerated() { n[code] = String(i) }
        for (i, code) in functionKeys.enumerated() { n[code] = "F\(i + 1)" }
        return n
    }()
    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                       kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    /// 모든 앱에서 쓰는 기본 단축키는 막습니다.
    private static let reserved: Set<Int> = [kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_A, kVK_ANSI_Z,
                                             kVK_ANSI_S, kVK_ANSI_F, kVK_ANSI_N, kVK_ANSI_T, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_P,
                                             kVK_ANSI_O, kVK_Tab, kVK_Space]

    /// 쓸 수 없는 이유. 쓸 수 있으면 nil.
    var problem: String? {
        if flags.intersection([.command, .option, .control]).isEmpty && !isFunctionKey {
            return "⌘, ⌥, ⌃ 중 하나를 함께 누르세요."
        }
        if flags == .command && Self.reserved.contains(Int(keyCode)) {
            return "\(label)는 다른 앱에서 쓰는 기본 단축키라 사용할 수 없습니다."
        }
        return nil
    }
}

/// 전역 단축키 등록과 새 단축키 입력.
final class ShortcutCenter: ObservableObject {
    @Published private(set) var shortcut: Shortcut
    @Published private(set) var recording = false
    @Published private(set) var message: String?
    var onPress: (() -> Void)?

    private static let key = "toggleShortcut"
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var monitor: Any?
    private var resign: NSObjectProtocol?

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        shortcut = saved.flatMap { $0.problem == nil ? $0 : nil } ?? .standard
    }

    func install() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<ShortcutCenter>.fromOpaque(context).takeUnretainedValue().onPress?()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if !register() { message = "\(shortcut.label) 단축키를 등록하지 못했습니다. 다른 단축키로 바꾸세요." }
    }
    func uninstall() {
        stopRecording()
        unregister()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func register() -> Bool {
        unregister()
        return RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, EventHotKeyID(signature: 0x4D574356, id: 1),
                                   GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    func startRecording() {
        guard !recording else { return }
        recording = true; message = nil
        unregister() // 지금 쓰는 단축키도 다시 입력할 수 있게 잠시 해제합니다.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.capture(event)
            return nil
        }
        resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in self?.cancel() }
    }
    func cancel() {
        guard recording else { return }
        stopRecording()
        _ = register()
    }
    func reset() { cancel(); apply(.standard) }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil; resign = nil
        if recording { recording = false }
    }
    private func capture(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == UInt16(kVK_Escape) && flags.isEmpty { return cancel() }
        let next = Shortcut(keyCode: UInt32(event.keyCode), modifiers: flags.rawValue)
        if let problem = next.problem { message = problem; return }
        stopRecording()
        apply(next)
    }
    private func apply(_ next: Shortcut) {
        let previous = shortcut
        shortcut = next
        if register() {
            message = nil
            if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.key) }
        } else {
            shortcut = previous
            _ = register()
            message = "\(next.label)는 이미 사용 중이라 등록하지 못했습니다."
        }
    }
}
