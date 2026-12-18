import AppKit
import ApplicationServices

struct CursorScreen: Equatable {
    let bounds:CGRect
    let scaleX:Double
    let scaleY:Double
}
struct GameCursorArea: Equatable {
    let window:CGRect
    let bounds:CGRect
    let scaleX:Double
    let scaleY:Double
    static func make(window:CGRect,screen:CursorScreen,titleBarHeight:CGFloat = 28) -> GameCursorArea? {
        guard window.width >= 64, window.height >= 64,
              screen.scaleX.isFinite, screen.scaleY.isFinite,
              screen.scaleX > 0, screen.scaleY > 0 else { return nil }
        guard titleBarHeight.isFinite, titleBarHeight >= 0 else { return nil }
        let fullScreen = abs(window.minX-screen.bounds.minX) <= 1 &&
            abs(window.minY-screen.bounds.minY) <= 1 &&
            abs(window.width-screen.bounds.width) <= 1 && abs(window.height-screen.bounds.height) <= 1
        let titleInset:CGFloat = fullScreen ? 0 : titleBarHeight
        guard window.height > titleInset else { return nil }
        let content = CGRect(x:window.minX,y:window.minY+titleInset,width:window.width,height:window.height-titleInset)
        // Exclude the title strip, then inset 2 rendering pixels on each edge.
        let padded = content.insetBy(dx:2/screen.scaleX,dy:2/screen.scaleY)
        let clipped = padded.intersection(screen.bounds)
        guard !clipped.isNull, clipped.width >= 1/screen.scaleX, clipped.height >= 1/screen.scaleY else { return nil }
        return GameCursorArea(window:window,bounds:clipped,scaleX:screen.scaleX,scaleY:screen.scaleY)
    }
}

/// CGWindow metadata only; no AX calls to the game's UI thread. One outstanding
/// worker query at a time, with stale-result rejection after focus changes.
final class GameCursorAreaTracker {
    var onUpdate:((GameCursorArea?) -> Void)?
    private let queue = DispatchQueue(label:"local.mouselockcurve.game-area",qos:.utility)
    private var timer:Timer?
    private var pid:pid_t?
    private var generation:UInt64 = 0
    private var busy = false
    private var misses = 0
    init() {
        timer = Timer(timeInterval:0.1,repeats:true) { [weak self] _ in self?.query() }
        if let timer { RunLoop.main.add(timer,forMode:.common) }
    }
    deinit { timer?.invalidate() }
    func track(_ next:pid_t?) {
        guard next != pid else { return }
        generation &+= 1; pid = next; misses = 0
        if next == nil { onUpdate?(nil) } else { query() }
    }
    private func query() {
        guard let pid, !busy else { return }
        let displayIDs = NSScreen.screens.compactMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        }
        let sample = NSRect(x:0,y:0,width:400,height:300)
        let titleHeight = max(28,NSWindow.frameRect(forContentRect:sample,styleMask:.titled).height-sample.height)
        busy = true
        let token = generation
        queue.async { [weak self] in
            let screens = displayIDs.compactMap { id -> CursorScreen? in
                guard let mode = CGDisplayCopyDisplayMode(id) else { return nil }
                let bounds = CGDisplayBounds(id)
                guard bounds.width > 0, bounds.height > 0 else { return nil }
                return CursorScreen(bounds:bounds,scaleX:Double(mode.pixelWidth)/bounds.width,scaleY:Double(mode.pixelHeight)/bounds.height)
            }
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
            let frame = windows.compactMap { item -> CGRect? in
                guard (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                      (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let data = item[kCGWindowBounds as String] as? [String:Any],
                      let rect = CGRect(dictionaryRepresentation:data as CFDictionary),rect.width >= 64,rect.height >= 64 else { return nil }
                return rect
            }.max { $0.width*$0.height < $1.width*$1.height }
            let result = frame.flatMap { frame -> GameCursorArea? in
                let screen = screens.filter { $0.bounds.intersects(frame) }.max {
                    let a = $0.bounds.intersection(frame), b = $1.bounds.intersection(frame)
                    return a.width*a.height < b.width*b.height
                }
                return screen.flatMap { GameCursorArea.make(window:frame,screen:$0,titleBarHeight:titleHeight) }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard self.generation == token, self.pid == pid,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                if result == nil {
                    self.misses += 1
                    if self.misses < 3 { return }
                } else { self.misses = 0 }
                self.onUpdate?(result)
            }
        }
    }
}
