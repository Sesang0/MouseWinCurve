import AppKit
import ServiceManagement

final class LoginStartup: ObservableObject {
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var errorMessage: String?
    private var observer: NSObjectProtocol?
    var registered: Bool { status == .enabled || status == .requiresApproval }
    init() {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    func refresh() { let s = SMAppService.mainApp.status; if s != status { status = s } }
    func set(_ on: Bool) {
        errorMessage = nil
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { errorMessage = "변경하지 못했습니다: \(error.localizedDescription)" }
        refresh()
    }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
