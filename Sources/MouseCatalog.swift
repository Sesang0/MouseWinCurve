import Foundation
import IOKit.hid

struct MouseDevice: Identifiable, Equatable {
    let id: UInt64
    let name: String
    let vendor: Int
    let product: Int
    static func identifier(_ device: IOHIDDevice) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id)
        return id
    }
}

final class MouseCatalog: ObservableObject {
    @Published private(set) var devices: [MouseDevice] = []
    @Published private(set) var selected: UInt64 = 0
    /// 사용자가 직접 고른 상태. 이때는 다른 마우스를 움직여도 바꾸지 않습니다.
    @Published private(set) var pinned = false
    @Published var currentInput = ""
    @Published private(set) var target = 0
    @Published var targetInput = ""

    var onUnavailable: (() -> Void)?
    var preserveSelection = false
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var timer: Timer?
    private var saved: [UInt64: (String, Int, String)] = [:]

    var selectedDevice: MouseDevice? { devices.first { $0.id == selected } }
    var current: Int? { Int(currentInput.trimmingCharacters(in: .whitespaces)) }
    var currentIsInvalid: Bool { !currentInput.isEmpty && !(current.map(DPIConversion.valid.contains) ?? false) }
    var requestedTarget: Int? {
        guard let v = Int(targetInput.trimmingCharacters(in: .whitespaces)), DPIConversion.valid.contains(v) else { return nil }
        return v
    }
    var canApplyTarget: Bool { requestedTarget.map { DPIConversion.ratio(current: current, target: $0) != nil } ?? false }
    var ratio: Double? { DPIConversion.ratio(current: current, target: target) }
    func applyTarget() { if canApplyTarget, let v = requestedTarget { target = v } }
    func clearTarget() { target = 0; targetInput = "" }

    init() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                                                kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(manager, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            Unmanaged<MouseCatalog>.fromOpaque(context).takeUnretainedValue().observeMotion(value)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        _ = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        refreshDevices()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refreshDevices() }
    }

    /// 실제로 움직인 마우스를 자동으로 선택합니다.
    private func observeMotion(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == UInt32(kHIDPage_GenericDesktop), IOHIDElementIsRelative(element),
              [kHIDUsage_GD_X, kHIDUsage_GD_Y].contains(Int(IOHIDElementGetUsage(element))),
              IOHIDValueGetIntegerValue(value) != 0 else { return }
        let id = MouseDevice.identifier(IOHIDElementGetDevice(element))
        guard id != selected, !preserveSelection, !pinned else { return }
        if !devices.contains(where: { $0.id == id }) { refreshDevices() }
        if devices.contains(where: { $0.id == id }) { choose(id) }
    }

    func refreshDevices() {
        let all = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let found = all.compactMap { d -> MouseDevice? in
            func number(_ key: String) -> Int { (IOHIDDeviceGetProperty(d, key as CFString) as? NSNumber)?.intValue ?? 0 }
            let name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "이름 없는 마우스"
            if name.localizedCaseInsensitiveContains("trackpad") { return nil }
            return MouseDevice(id: MouseDevice.identifier(d), name: name, vendor: number(kIOHIDVendorIDKey), product: number(kIOHIDProductIDKey))
        }.sorted { ($0.vendor, $0.id) < ($1.vendor, $1.id) }
        if found != devices { devices = found } // 바뀐 게 없으면 화면을 다시 그리지 않습니다.
        if !devices.contains(where: { $0.id == selected }) {
            if preserveSelection { return }
            if selected != 0 { onUnavailable?() }
            if pinned { pinned = false }
            choose(devices.first?.id ?? 0)
        }
    }

    /// 0은 자동 선택입니다.
    func pick(_ id: UInt64) {
        pinned = id != 0
        if id != 0 { choose(id) }
    }

    private func choose(_ id: UInt64) {
        guard id != selected else { return }
        if selected != 0 { saved[selected] = (currentInput, target, targetInput) }
        selected = id
        (currentInput, target, targetInput) = saved[id] ?? ("", 0, "")
    }
}
