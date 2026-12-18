import AppKit
import Combine

/// 사용자 설정. 이전 버전의 저장 키를 그대로 씁니다.
final class AppSettings: ObservableObject {
    private let store = UserDefaults.standard
    @Published var pointerStep: Int { didSet { store.set(pointerStep, forKey: "pointerStep") } }
    @Published var enhance: Bool { didSet { store.set(enhance, forKey: "enhance") } }
    /// 0은 맥과 같은 크기, 그 외에는 윈도우 화면 배율(%)입니다.
    @Published var windowsScale: Int { didSet { store.set(windowsScale, forKey: "windowsScale") } }
    @Published var unrestricted: Bool { didSet { store.set(unrestricted, forKey: "unrestrictedAcceleration") } }
    @Published var width: String { didSet { store.set(width, forKey: "logicalWidth") } }
    @Published var height: String { didSet { store.set(height, forKey: "logicalHeight") } }
    @Published var display = CGMainDisplayID()

    init() {
        // 없앤 시스템 방식의 저장값을 지웁니다.
        store.removeObject(forKey: "curveMethod"); store.removeObject(forKey: "systemCurveInstalled")
        pointerStep = min(11, max(1, store.object(forKey: "pointerStep") as? Int ?? 6))
        enhance = store.object(forKey: "enhance") as? Bool ?? true
        let scale = store.object(forKey: "windowsScale") as? Int ?? 100
        windowsScale = [0, 100, 125, 150, 175, 200].contains(scale) ? scale : 100
        // 새 사용자는 제한 없음이 기본이고, 영역을 저장해 둔 사용자는 그 설정을 유지합니다.
        unrestricted = store.object(forKey: "unrestrictedAcceleration") as? Bool ?? (store.object(forKey: "logicalWidth") == nil)
        width = store.string(forKey: "logicalWidth") ?? ""
        height = store.string(forKey: "logicalHeight") ?? ""
    }
    var windowsDPI: Int? { windowsScale == 0 ? nil : windowsScale * 96 / 100 }
}

/// 롤 전용 설정과 게임 창 추적.
final class LeagueProfile: ObservableObject {
    private let store = UserDefaults.standard
    @Published var onlyInGame: Bool { didSet { store.set(onlyInGame, forKey: "leagueOnlyLock") } }
    @Published var enabled: Bool { didSet { store.set(enabled, forKey: "leagueEnabled") } }
    /// 윈도우용 롤의 인게임 마우스 속도. 이전 버전의 추가 속도와 의미가 달라 새 키에 저장합니다.
    @Published var speed: Int { didSet { store.set(speed, forKey: "leagueWindowsSpeed") } }
    @Published var enhance: Bool { didSet { store.set(enhance, forKey: "leagueEnhance") } }
    /// 윈도우에서 롤을 하던 해상도의 너비와 디스플레이 배율(%).
    @Published var windowsWidth: Int { didSet { store.set(windowsWidth, forKey: "leagueWindowsWidth") } }
    @Published var windowsScale: Int { didSet { store.set(windowsScale, forKey: "leagueWindowsScale") } }
    @Published private(set) var targetDPI: Int { didSet { store.set(targetDPI, forKey: "leagueDPI") } }
    @Published var dpiInput: String
    @Published private(set) var gameForeground = false
    @Published private(set) var area: GameCursorArea?
    private let tracker = GameCursorAreaTracker()
    private var observers: [NSObjectProtocol] = []

    static let resolutions: [(width: Int, height: Int)] = [(1280, 720), (1366, 768), (1600, 900), (1920, 1080), (2560, 1440), (3840, 2160)]
    static let scales = [100, 125, 150, 175, 200]

    var applies: Bool { enabled && gameForeground }
    var requestedDPI: Int? {
        guard let n = Int(dpiInput.trimmingCharacters(in: .whitespaces)), DPIConversion.valid.contains(n) else { return nil }
        return n
    }
    func applyDPI() { if let n = requestedDPI { targetDPI = n } }
    func clearDPI() { targetDPI = 0; dpiInput = "" }

    init() {
        onlyInGame = store.bool(forKey: "leagueOnlyLock")
        enabled = store.bool(forKey: "leagueEnabled")
        speed = LeagueGame.snapped(store.object(forKey: "leagueWindowsSpeed") as? Int ?? 50)
        enhance = store.object(forKey: "leagueEnhance") as? Bool ?? true
        let savedWidth = store.object(forKey: "leagueWindowsWidth") as? Int ?? 1600
        windowsWidth = Self.resolutions.contains { $0.width == savedWidth } ? savedWidth : 1600
        let savedScale = store.object(forKey: "leagueWindowsScale") as? Int ?? 125
        windowsScale = Self.scales.contains(savedScale) ? savedScale : 125
        let dpi = store.integer(forKey: "leagueDPI")
        targetDPI = DPIConversion.valid.contains(dpi) ? dpi : 0
        dpiInput = DPIConversion.valid.contains(dpi) ? String(dpi) : ""
        tracker.onUpdate = { [weak self] next in
            guard let self, self.gameForeground, self.area != next else { return }
            self.area = next
        }
        refreshFocus()
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshFocus() })
        }
    }
    deinit { observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) } }

    func refreshFocus() {
        let app = NSWorkspace.shared.frontmostApplication
        let isGame = LeagueGame.matches(bundleID: app?.bundleIdentifier, executable: app?.executableURL?.lastPathComponent)
        if gameForeground != isGame { area = nil; gameForeground = isGame }
        tracker.track(isGame ? app?.processIdentifier : nil)
    }
}
