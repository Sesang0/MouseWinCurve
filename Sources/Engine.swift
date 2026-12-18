import AppKit
import Combine

/// 켜기/끄기, 게임·잠자기 대기, 설정 반영을 맡습니다. 실제 입력 처리는 InputPipeline이 합니다.
final class MouseEngine: ObservableObject {
    enum Phase { case off, running, waitingForGame, suspended }

    @Published private(set) var phase = Phase.off
    @Published private(set) var message = ""
    @Published private(set) var failed = false

    private let settings: AppSettings
    private let league: LeagueProfile
    private let mice: MouseCatalog
    private var pipeline: InputPipeline?
    private var availability = SessionAvailability()
    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var overlay: NSWindow?
    private var overlayRegion: CGRect?
    private var resume: DispatchWorkItem?

    var active: Bool { phase != .off }

    init(settings: AppSettings, league: LeagueProfile, mice: MouseCatalog) {
        self.settings = settings; self.league = league; self.mice = mice
        mice.onUnavailable = { [weak self] in
            guard let self, self.active, self.phase != .suspended else { return }
            self.turnOff(error: "마우스 연결이 끊어져 앱을 껐습니다.")
        }
        // 설정, 게임 포커스, 마우스가 바뀌면 켜진 상태 그대로 반영합니다.
        Publishers.Merge3(settings.objectWillChange, league.objectWillChange, mice.objectWillChange)
            .debounce(for: .milliseconds(30), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.evaluate() }
            .store(in: &subscriptions)
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.evaluate() })
        let changes: [(Notification.Name, SessionAvailability.Reason, Bool)] = [
            (NSWorkspace.willSleepNotification, .sleep, true), (NSWorkspace.didWakeNotification, .sleep, false),
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true), (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true), (NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false)
        ]
        for (name, reason, blocked) in changes {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.session(reason, blocked) })
        }
        for (name, blocked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in self?.session(.locked, blocked) })
        }
    }

    // MARK: 켜기 / 끄기

    static var hasPermissions: Bool { AXIsProcessTrusted() && CGPreflightListenEventAccess() }

    func toggle() { active ? turnOff() : turnOn() }

    func turnOn() {
        guard !active else { return }
        guard Self.hasPermissions else { return turnOff(error: "권한이 필요합니다. 아래 안내에 따라 허용한 뒤 앱을 다시 실행하세요.") }
        guard mice.selectedDevice != nil else { return turnOff(error: "연결된 마우스가 없습니다.") }
        phase = .waitingForGame // evaluate()가 실제 상태를 정합니다.
        failed = false
        evaluate()
    }

    func turnOff(error: String? = nil) {
        resume?.cancel(); resume = nil
        close()
        mice.preserveSelection = false
        phase = .off
        failed = error != nil
        message = error ?? ""
    }

    func requestPermissions() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        _ = CGRequestListenEventAccess()
    }

    // MARK: 상태 결정

    private func evaluate() {
        guard active, resume == nil else { return }
        guard availability.available else {
            close(); phase = .suspended; mice.preserveSelection = true
            message = "화면 잠금이 풀리면 다시 적용됩니다."
            return
        }
        let inGame = league.gameForeground
        // '롤에서만'은 영역 제한에만 해당합니다. 제한 없음이면 평소에도 가속을 적용합니다.
        if (league.onlyInGame && !inGame && !settings.unrestricted) || (inGame && league.area == nil) {
            close(); phase = .waitingForGame
            message = inGame ? "게임 창을 확인하고 있습니다." : "롤 게임 화면으로 전환하면 적용됩니다."
            return
        }
        guard let mouse = mice.selectedDevice else { return turnOff(error: "연결된 마우스가 없습니다.") }
        guard let ratio = league.applies ? DPIConversion.ratio(current: mice.current, target: league.targetDPI) : mice.ratio else {
            return turnOff(error: "목표 DPI를 쓰려면 \(mouse.name)의 현재 DPI를 입력하세요.")
        }
        // 롤에서는 윈도우용 롤과 같은 값을 쓰고, 가속을 켰을 때만 평소 포인터 속도를 기준으로 삼습니다.
        let pointerSpeed = WindowsSpeed.registryValue(settings.pointerStep)
        let motion = league.applies
            ? MotionSettings(enhanced: league.enhance, sensitivity: LeagueGame.sensitivity(league.speed), base: pointerSpeed, dpiRatio: ratio, windowsDPI: league.windowsScale * 96 / 100)
            : MotionSettings(enhanced: settings.enhance, sensitivity: pointerSpeed, dpiRatio: ratio, windowsDPI: settings.windowsDPI)
        let area: PointerArea
        var border: CGRect?
        if inGame, let game = league.area {
            if league.applies {
                let scale = LeagueGame.pixelsPerPoint(windowsWidth: league.windowsWidth, windowWidth: game.window.width)
                area = .region(game.bounds, scaleX: scale, scaleY: scale)
            } else {
                area = .region(game.bounds, scaleX: game.scaleX, scaleY: game.scaleY)
            }
        } else if settings.unrestricted {
            let screens = Self.screens()
            guard !screens.isEmpty else { return turnOff(error: "화면 정보를 읽지 못했습니다.") }
            area = .desktop(screens)
        } else {
            guard let screen = Self.screen(settings.display) ?? Self.screen(CGMainDisplayID()) else { return turnOff(error: "선택한 디스플레이를 찾을 수 없습니다.") }
            guard let w = Double(settings.width), let h = Double(settings.height), w >= 64, h >= 64,
                  w <= screen.bounds.width, h <= screen.bounds.height else {
                return turnOff(error: "제한 영역은 64 이상, 화면 크기 이하로 입력하세요.")
            }
            let r = CGRect(x: screen.bounds.midX - w/2, y: screen.bounds.midY - h/2, width: w, height: h)
            area = .region(r, scaleX: screen.scaleX, scaleY: screen.scaleY)
            if r != screen.bounds { border = r }
        }
        let config = InputPipeline.Config(device: mouse.id, motion: motion, area: area)
        if let pipeline { pipeline.update(config) } else {
            let next = InputPipeline(config: config)
            next.onFailure = { [weak self, weak next] f in
                guard let self, let next, self.pipeline === next else { return }
                self.turnOff(error: f.rawValue)
            }
            if let failure = next.start() { return turnOff(error: failure.rawValue) }
            pipeline = next
            startTimer()
        }
        showBorder(border)
        if phase != .running { phase = .running }
        if !message.isEmpty { message = "" }
    }

    private func close() {
        pipeline?.stop(); pipeline = nil
        timer?.invalidate(); timer = nil
        showBorder(nil)
    }

    private func session(_ reason: SessionAvailability.Reason, _ blocked: Bool) {
        availability.set(reason, blocked: blocked)
        resume?.cancel(); resume = nil
        guard active else { return }
        if !availability.available { evaluate() } else if phase == .suspended { scheduleResume(0) }
    }

    /// 블루투스 마우스는 잠금 해제 뒤 늦게 돌아올 수 있어 약 10초까지 기다립니다.
    private func scheduleResume(_ attempt: Int) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.availability.available, self.phase == .suspended else { return }
            self.resume = nil
            self.mice.refreshDevices()
            if self.mice.selectedDevice == nil {
                if attempt < 20 { self.scheduleResume(attempt + 1) }
                else { self.turnOff(error: "마우스가 다시 연결되지 않아 앱을 껐습니다.") }
                return
            }
            self.mice.preserveSelection = false
            self.league.refreshFocus()
            self.evaluate()
        }
        resume = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: 주기 확인 (입력 스레드와 무관)

    private func startTimer() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard phase == .running else { return }
        if !Self.hasPermissions { return turnOff(error: "권한이 해제되어 앱을 껐습니다.") }
    }

    // MARK: 화면

    static func screen(_ id: CGDirectDisplayID) -> CursorScreen? {
        guard CGDisplayIsActive(id) != 0, let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        let r = CGDisplayBounds(id)
        guard r.width > 0, r.height > 0 else { return nil }
        return CursorScreen(bounds: r, scaleX: Double(mode.pixelWidth)/r.width, scaleY: Double(mode.pixelHeight)/r.height)
    }
    static func displayID(_ s: NSScreen) -> CGDirectDisplayID? {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    static func screens() -> [CursorScreen] { NSScreen.screens.compactMap { displayID($0).flatMap(screen) } }

    private func showBorder(_ region: CGRect?) {
        guard region != overlayRegion else { return }
        overlay?.orderOut(nil); overlay = nil; overlayRegion = region
        guard let region else { return }
        let frame = NSRect(x: region.minX, y: CGDisplayBounds(CGMainDisplayID()).height - region.maxY, width: region.width, height: region.height)
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false; w.backgroundColor = .clear; w.ignoresMouseEvents = true; w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = NSView(frame: NSRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        v.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        v.layer?.borderWidth = 1
        w.contentView = v; w.orderFrontRegardless(); overlay = w
    }
}
