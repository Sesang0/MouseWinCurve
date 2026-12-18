import SwiftUI
import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = AppSettings()
    private let league = LeagueProfile()
    private let mice = MouseCatalog()
    private let startup = LoginStartup()
    private let shortcuts = ShortcutCenter()
    private lazy var engine = MouseEngine(settings: settings, league: league, mice: mice)
    private var window: NSWindow!
    private var leagueWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private let toggleItem = NSMenuItem(title: "켜기", action: #selector(toggleActivation), keyEquivalent: "")
    private var watches: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        let view = MainView(engine: engine, settings: settings, mice: mice, startup: startup, shortcuts: shortcuts,
                            openLeague: { [weak self] in self?.showLeague() })
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 680), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "MouseWinCurve"
        window.contentView = NSHostingView(rootView: view)
        window.isReleasedWhenClosed = false
        window.center()
        buildStatusItem()
        shortcuts.onPress = { [weak self] in self?.toggleActivation() }
        shortcuts.install()
        shortcuts.$shortcut.sink { [weak self] s in self?.statusItem.button?.toolTip = "MouseWinCurve (\(s.label)로 켜기/끄기)" }.store(in: &watches)
        engine.$phase.receive(on: DispatchQueue.main).sink { [weak self] phase in
            self?.toggleItem.title = phase == .off ? "켜기" : "끄기"
            self?.statusItem.button?.appearsDisabled = phase == .off
        }.store(in: &watches)
        showWindow()
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let app = NSMenuItem(); main.addItem(app)
        app.submenu = NSMenu()
        app.submenu?.addItem(withTitle: "MouseWinCurve 종료", action: #selector(quit), keyEquivalent: "q").target = self
        let edit = NSMenuItem(); main.addItem(edit)
        edit.submenu = NSMenu(title: "편집")
        edit.submenu?.addItem(withTitle: "잘라내기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.submenu?.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.submenu?.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.submenu?.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let win = NSMenuItem(); main.addItem(win)
        win.submenu = NSMenu(title: "윈도우")
        win.submenu?.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let url = Bundle.main.url(forResource: "MenuIcon", withExtension: "png"), let icon = NSImage(contentsOf: url) {
            icon.size = NSSize(width: 18, height: 18); icon.isTemplate = true
            statusItem.button?.image = icon
        } else { statusItem.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "MouseWinCurve") }
        let menu = NSMenu()
        toggleItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "설정 열기", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "롤 설정", action: #selector(showLeague), keyEquivalent: "").target = self
        menu.addItem(withTitle: "종료", action: #selector(quit), keyEquivalent: "").target = self
        statusItem.menu = menu
    }

    @objc func toggleActivation() {
        engine.toggle()
        if engine.failed { showWindow() } // 켜지 못한 이유를 보여 줍니다.
    }
    @objc func showWindow() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func showLeague() {
        if leagueWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 690), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "리그 오브 레전드 설정"
            w.contentView = NSHostingView(rootView: LeagueView(league: league, mice: mice, settings: settings, engine: engine))
            w.isReleasedWhenClosed = false
            w.center()
            leagueWindow = w
        }
        leagueWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        shortcuts.uninstall()
        engine.turnOff()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
}

@main struct Launcher {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
