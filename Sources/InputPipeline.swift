import Foundation
import IOKit.hid
import ApplicationServices

/// 입력 처리 전용 스레드. 설정 화면이나 장치 검색이 커서를 늦추지 않도록 메인 스레드와 분리합니다.
final class InputPipeline {
    struct Config: Equatable {
        var device: UInt64
        var motion: MotionSettings
        var area: PointerArea
    }
    enum Failure: String {
        case hid = "마우스 입력을 열지 못했습니다. 입력 모니터링 권한을 확인한 뒤 앱을 다시 실행하세요."
        case tap = "포인터 제어 권한을 얻지 못했습니다. 손쉬운 사용 권한을 확인한 뒤 앱을 다시 실행하세요."
        case interrupted = "macOS가 포인터 제어를 중단해 앱을 껐습니다. 다시 켜세요."
    }

    var onFailure: ((Failure) -> Void)?

    private let lock = NSLock()
    private var config: Config
    private var pointer = WindowsPointer()
    private var carry = DeltaCarry()
    private var position = CGPoint.zero   // 계산된 위치
    private var delivered = CGPoint.zero  // 앱에 마지막으로 전달한 위치
    private var shown = CGPoint.zero      // 화면 커서의 마지막 위치
    private var pending: [(stamp: UInt64, dx: Double, dy: Double)] = []
    private var deviceIDs: [UnsafeMutableRawPointer: UInt64] = [:]
    private var lastReport = 0.0
    private var foreignEvents = 0
    private var timeouts: [Double] = []
    private var startStamp: UInt64 = 0
    private var stopping = false

    private var manager: IOHIDManager?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var flush: CFRunLoopTimer?
    private var runLoop: CFRunLoop?
    private let finished = DispatchSemaphore(value: 0)

    init(config: Config) { self.config = config }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    // MARK: 메인 스레드에서 호출

    func start() -> Failure? {
        let ready = DispatchSemaphore(value: 0)
        var failure: Failure?
        let thread = Thread { [self] in
            failure = setUp()
            let ok = failure == nil
            ready.signal()
            if ok {
                while !locked({ stopping }) { CFRunLoopRunInMode(.defaultMode, 1, false) }
            }
            tearDown()
            finished.signal()
        }
        thread.name = "MouseWinCurve input"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return failure
    }

    func stop() {
        let loop = locked { () -> CFRunLoop? in stopping = true; return runLoop }
        if let loop { CFRunLoopStop(loop) }
        _ = finished.wait(timeout: .now() + 2)
    }

    func update(_ next: Config) {
        locked {
            guard next != config else { return }
            if next.device != config.device { pending.removeAll(keepingCapacity: true) }
            let areaChanged = next.area != config.area
            config = next
            guard areaChanged else { return }
            let clamped = next.area.clamp(position)
            if clamped != position { position = clamped; delivered = clamped; warp(clamped) }
        }
    }

    // MARK: 입력 스레드

    private func setUp() -> Failure? {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let loop = CFRunLoopGetCurrent()!
        locked { runLoop = loop; startStamp = mach_absolute_time() }

        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                                          kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(m, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            Unmanaged<InputPipeline>.fromOpaque(context).takeUnretainedValue().receive(value)
        }, context)
        IOHIDManagerScheduleWithRunLoop(m, loop, CFRunLoopMode.defaultMode.rawValue)
        manager = m
        guard IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return .hid }

        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let keep = Unmanaged<InputPipeline>.fromOpaque(context).takeUnretainedValue().filter(type, event)
            return keep ? Unmanaged.passUnretained(event) : nil
        }, userInfo: context) else { return .tap }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(loop, source, .defaultMode)

        // 마지막 보고 뒤에 시스템 이벤트가 오지 않으면 남은 이동을 직접 반영합니다.
        flush = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1e9, 3600, 0, 0) { [weak self] _ in
            self?.flushRemaining()
        }
        CFRunLoopAddTimer(loop, flush, .defaultMode)

        _ = mwc_disable_warp_suppression()
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        locked {
            let current = CGEvent(source: nil)?.location ?? .zero
            position = config.area.clamp(current)
            delivered = position; shown = position
            if position != current { warp(position) }
        }
        CGEvent.tapEnable(tap: t, enable: true)
        return nil
    }

    private func tearDown() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopSourceInvalidate(source) }
        if let flush { CFRunLoopTimerInvalidate(flush) }
        if let manager, let loop = locked({ runLoop }) {
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, loop, CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        tap = nil; source = nil; flush = nil; manager = nil
        locked { runLoop = nil }
    }

    private func identifier(_ device: IOHIDDevice) -> UInt64 {
        let key = Unmanaged.passUnretained(device).toOpaque()
        if let id = deviceIDs[key] { return id }
        let id = MouseDevice.identifier(device)
        deviceIDs[key] = id
        return id
    }

    private func receive(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == UInt32(kHIDPage_GenericDesktop), IOHIDElementIsRelative(element) else { return }
        let usage = Int(IOHIDElementGetUsage(element))
        guard usage == kHIDUsage_GD_X || usage == kHIDUsage_GD_Y else { return }
        let stamp = IOHIDValueGetTimeStamp(value)
        let id = identifier(IOHIDElementGetDevice(element))
        let v = Double(IOHIDValueGetIntegerValue(value))
        locked {
            guard id == config.device, stamp >= startStamp else { return }
            // X와 Y는 같은 시각을 가진 한 보고입니다.
            if let i = pending.indices.last, pending[i].stamp == stamp {
                if usage == kHIDUsage_GD_X { pending[i].dx += v } else { pending[i].dy += v }
            } else {
                pending.append((stamp, usage == kHIDUsage_GD_X ? v : 0, usage == kHIDUsage_GD_Y ? v : 0))
            }
            lastReport = CFAbsoluteTimeGetCurrent()
            foreignEvents = 0
            if let flush { CFRunLoopTimerSetNextFireDate(flush, lastReport + 0.008) }
        }
    }

    /// 보고마다 따로 곡선을 적용합니다. 여러 보고를 합쳐 계산하지 않습니다.
    private func drain() {
        for r in pending {
            let scale = config.area.scale(at: position)
            let px = pointer.move(dx: r.dx, dy: r.dy, settings: config.motion, scale: scale.x)
            position = config.area.moved(from: position, pixels: px)
        }
        pending.removeAll(keepingCapacity: true)
    }

    private func flushRemaining() {
        locked {
            guard !stopping else { return }
            drain()
            if position != shown { warp(position) }
        }
    }

    private func warp(_ p: CGPoint) {
        CGWarpMouseCursorPosition(p)
        shown = p
    }

    /// false를 돌려주면 이벤트를 버립니다.
    private func filter(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { recoverTap(); return true }
        return locked {
            guard !stopping else { return true }
            let isMove = type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged
            return retarget(type, event, isMove)
        }
    }

    private func retarget(_ type: CGEventType, _ event: CGEvent, _ isMove: Bool) -> Bool {
        drain()
        guard isMove else {
            event.location = position
            if position != shown { warp(position) } // 클릭 위치와 보이는 커서를 맞춥니다.
            return true
        }
        let native = event.location
        if CFAbsoluteTimeGetCurrent() - lastReport > 0.15 {
            // 선택한 마우스의 보고가 없는 이동: 트랙패드 등 다른 장치입니다. 위치만 따라갑니다.
            foreignEvents += 1
            if foreignEvents >= 3 {
                let p = config.area.clamp(native)
                position = p; delivered = p; shown = native
                if p != native { event.location = p; warp(p) }
                return true
            }
        }
        let moved = carry.take(position.x - delivered.x, position.y - delivered.y)
        let stationary = type == .mouseMoved && position == delivered
        event.location = position
        event.setIntegerValueField(.mouseEventDeltaX, value: moved.x)
        event.setIntegerValueField(.mouseEventDeltaY, value: moved.y)
        delivered = position
        shown = native
        if native != position { warp(position) }
        return !stationary
    }

    private func recoverTap() {
        let now = CFAbsoluteTimeGetCurrent()
        timeouts = timeouts.filter { now - $0 < 10 } + [now]
        if timeouts.count <= 3, let tap { CGEvent.tapEnable(tap: tap, enable: true); return }
        DispatchQueue.main.async { [weak self] in self?.onFailure?(.interrupted) }
    }
}
