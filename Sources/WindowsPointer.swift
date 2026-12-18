import Foundation
import CoreGraphics

/// 윈도우 11 "포인터 정확도 향상"의 기본 곡선과 16.16 고정소수점 계산입니다.
/// 근거: windows-pointer-linux의 win32kbase.sys 분석 문서(docs/research/windows-11.md).
struct WindowsBallistics {
    private static let knotsX: [Int64] = [0, 0x6E15, 0x14000, 0x3DC29, 0x280000]
    private static let knotsY: [Int64] = [0, 0x111FD, 0x42400, 0x12FC00, 0x1BBC000]
    static let one: Int64 = 1 << 16

    private let x: [Int64]
    private let slopes: [Int64]
    private let intercepts: [Int64]

    /// sensitivity는 MouseSensitivity 레지스트리 값(1~20)입니다.
    /// base는 여기에 곱하는 포인터 속도이며 10이면 영향이 없습니다.
    init(sensitivity: Int, base: Int = 10, dpi: Int) {
        let dpiFactor = (Int64(min(480, max(96, dpi))) << 16) / 120
        func factor(_ s: Int) -> Int64 { (Int64(min(20, max(1, s))) << 16) / 10 }
        let speedFactor = (factor(sensitivity) * factor(base)) >> 16
        let sx = Self.knotsX.map { ($0 * 0x38000) >> 16 }
        let sy = Self.knotsY.map { (((dpiFactor * $0) >> 16) * speedFactor) >> 16 }
        var m: [Int64] = [], b: [Int64] = []
        for i in 0..<4 {
            let slope = ((sy[i+1] - sy[i]) << 16) / (sx[i+1] - sx[i])
            m.append(slope)
            b.append(sy[i] - ((slope * sx[i]) >> 16))
        }
        x = sx; slopes = m; intercepts = b
    }

    func segment(_ distance: Int64) -> Int {
        for i in 0..<3 where distance <= x[i+1] { return i }
        return 3
    }

    func gain(segment: Int, distance: Int64) -> Int64 {
        guard distance > 0 else { return slopes[segment] }
        return slopes[segment] + (intercepts[segment] << 16) / distance
    }

    /// 화면 표시용: 한 축으로 counts만큼 움직인 보고 1회의 배율.
    func gain(counts: Double) -> Double {
        let d = Int64(max(0, counts) * Double(Self.one))
        return Double(gain(segment: segment(d), distance: d)) / Double(Self.one)
    }
}

/// 제어판의 11단계 슬라이더.
enum WindowsSpeed {
    static let steps = 1...11
    /// MouseSensitivity 레지스트리 값: 1, 2, 4, 6 … 20
    static func registryValue(_ step: Int) -> Int {
        let s = min(11, max(1, step))
        return s == 1 ? 1 : 2 * (s - 1)
    }
    /// 윈도우는 가속을 켰을 때와 껐을 때 서로 다른 배율표를 씁니다.
    static func multiplier(sensitivity: Int, enhanced: Bool) -> Double {
        let s = Double(min(20, max(1, sensitivity)))
        if enhanced { return s / 10 }
        return s <= 2 ? s / 32 : s <= 10 ? (s - 2) / 8 : (s - 6) / 4
    }
}

struct MotionSettings: Equatable {
    var enhanced = true
    /// MouseSensitivity 레지스트리 값(1~20). 가운데는 10입니다.
    var sensitivity = 10
    /// 가속을 켰을 때 곱하는 포인터 속도(1~20). 롤에서 평소 포인터 속도를 불러올 때만 씁니다.
    var base = 10
    var dpiRatio = 1.0
    /// 흉내 낼 윈도우 화면 배율의 DPI(100% = 96). nil이면 맥의 화면 배율을 따릅니다.
    var windowsDPI: Int? = 96

    func dpi(scale: Double) -> Int { windowsDPI ?? Int((96 * scale).rounded()) }
}

/// 마우스 보고 1회를 화면 픽셀 이동으로 바꿉니다. 이전 구간과 소수점 나머지를 기억합니다.
struct WindowsPointer {
    private var previousSegment = 0
    private var enhancedRest: (x: Int64, y: Int64) = (0, 0)
    private var linearRest: (x: Int64, y: Int64) = (0, 0)
    private var ballistics = WindowsBallistics(sensitivity: 10, dpi: 96)
    private var key = (sensitivity: 10, base: 10, dpi: 96)

    private static func fixed(_ value: Double) -> Int64 {
        guard value.isFinite else { return 0 }
        return Int64(min(1_000_000, max(-1_000_000, value)) * 65536)
    }

    mutating func move(dx: Double, dy: Double, settings: MotionSettings, scale: Double) -> (x: Int, y: Int) {
        let fx = Self.fixed(dx * settings.dpiRatio), fy = Self.fixed(dy * settings.dpiRatio)
        guard fx != 0 || fy != 0 else { return (0, 0) }
        guard settings.enhanced else {
            let gain = Self.fixed(WindowsSpeed.multiplier(sensitivity: settings.sensitivity, enhanced: false))
            return Self.emit(fx, fy, gain, &linearRest)
        }
        let dpi = settings.dpi(scale: scale)
        if key != (settings.sensitivity, settings.base, dpi) {
            key = (settings.sensitivity, settings.base, dpi)
            ballistics = WindowsBallistics(sensitivity: settings.sensitivity, base: settings.base, dpi: dpi)
        }
        // 윈도우는 실제 거리 대신 큰 축 + 작은 축의 절반을 씁니다.
        let ax = abs(fx), ay = abs(fy)
        let distance = max(ax, ay) + (min(ax, ay) >> 1)
        let segment = ballistics.segment(distance)
        var gain = ballistics.gain(segment: segment, distance: distance)
        // 더 빠른 구간으로 넘어가는 첫 보고에서만 이전 구간과 평균을 냅니다.
        if previousSegment < segment {
            gain = (gain + ballistics.gain(segment: previousSegment, distance: distance)) >> 1
        }
        previousSegment = segment
        return Self.emit(fx, fy, gain, &enhancedRest)
    }

    private static func emit(_ fx: Int64, _ fy: Int64, _ gain: Int64, _ rest: inout (x: Int64, y: Int64)) -> (x: Int, y: Int) {
        let tx = ((fx * gain) >> 16) + rest.x, ty = ((fy * gain) >> 16) + rest.y
        let one = WindowsBallistics.one
        rest = (tx % one, ty % one)
        return (Int(tx / one), Int(ty / one))
    }
}
