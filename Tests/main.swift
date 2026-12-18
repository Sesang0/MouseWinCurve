import Foundation
import CoreGraphics
import AppKit

func near(_ a: Double, _ b: Double, _ e: Double = 0.000001) { precondition(abs(a - b) < e, "\(a) != \(b)") }

// 별도로 구현한 기준 모델과 보고 단위로 정확히 같은지 확인합니다.
var compared = 0
for (sensitivity, dpi, input, expected) in referenceCases {
    var p = WindowsPointer()
    let s = MotionSettings(enhanced: true, sensitivity: sensitivity, dpiRatio: 1, windowsDPI: dpi)
    for (r, e) in zip(input, expected) {
        let out = p.move(dx: Double(r.0), dy: Double(r.1), settings: s, scale: 1)
        precondition(out == e, "speed \(sensitivity) dpi \(dpi) \(r): \(out) != \(e)")
        compared += 1
    }
}
print("PASS: 윈도우 기준 모델과 보고 \(compared)개 일치 (속도 8종, 배율 4종, 대각선, 구간 전환, 나머지)")

let on: [Double] = [0.1, 0.2, 0.4, 0.6, 0.8, 1, 1.2, 1.4, 1.6, 1.8, 2], off: [Double] = [1.0/32, 1.0/16, 0.25, 0.5, 0.75, 1, 1.5, 2, 2.5, 3, 3.5]
for i in 0..<11 {
    near(WindowsSpeed.multiplier(sensitivity: WindowsSpeed.registryValue(i + 1), enhanced: true), on[i])
    near(WindowsSpeed.multiplier(sensitivity: WindowsSpeed.registryValue(i + 1), enhanced: false), off[i])
}
print("PASS: 가속 켬/끔 배율표")

// 롤: 평소 포인터 속도를 불러와 인게임 속도와 곱합니다. 포인터 속도가 가운데(10)면 결과가 그대로입니다.
for (sensitivity, base, same) in [(7, 10, 7), (10, 6, 6), (10, 14, 14), (5, 12, 6), (14, 5, 7)] {
    let a = WindowsBallistics(sensitivity: sensitivity, base: base, dpi: 120), b = WindowsBallistics(sensitivity: same, dpi: 120)
    for c in [1.0, 2, 5, 10, 20, 60] { near(a.gain(counts: c), b.gain(counts: c), 0.0005) }
}
var first = WindowsPointer(), second = WindowsPointer()
for (dx, dy) in referenceCases[0].2 {
    let a = first.move(dx: Double(dx), dy: Double(dy), settings: MotionSettings(sensitivity: 10, base: 6, windowsDPI: 120), scale: 1)
    let b = second.move(dx: Double(dx), dy: Double(dy), settings: MotionSettings(sensitivity: 6, windowsDPI: 120), scale: 1)
    precondition(a == b)
}
print("PASS: 롤에서 평소 포인터 속도 불러오기")

var slow = WindowsPointer(); var total = 0
for _ in 0..<1000 { total += slow.move(dx: 1, dy: 0, settings: MotionSettings(enhanced: false, sensitivity: 6), scale: 1).x }
precondition(total == 500)
var zero = WindowsPointer()
precondition(zero.move(dx: 0, dy: 0, settings: MotionSettings(), scale: 1) == (0, 0))
var extreme = WindowsPointer()
_ = extreme.move(dx: 32767, dy: -32767, settings: MotionSettings(sensitivity: 20, dpiRatio: 57343, windowsDPI: 480), scale: 1)
print("PASS: 느린 이동 누적, 정지 보고, 극단값")

var carry = DeltaCarry(); var sum: Int64 = 0
for _ in 0..<1000 { sum += carry.take(0.25, -0.25).x }
precondition(sum == 250)
print("PASS: 소수점 delta 누적")

let region = PointerArea.region(CGRect(x: 100, y: 100, width: 800, height: 600), scaleX: 2, scaleY: 2)
precondition(region.clamp(CGPoint(x: 5000, y: -5)) == CGPoint(x: 899.5, y: 100))
precondition(region.moved(from: CGPoint(x: 899.5, y: 300), pixels: (-1, 0)) == CGPoint(x: 899, y: 300))
let desktop = PointerArea.desktop([CursorScreen(bounds: CGRect(x: 0, y: 0, width: 100, height: 100), scaleX: 1, scaleY: 1),
                                   CursorScreen(bounds: CGRect(x: 100, y: 0, width: 100, height: 100), scaleX: 2, scaleY: 2)])
precondition(desktop.moved(from: CGPoint(x: 99, y: 50), pixels: (3, 0)) == CGPoint(x: 102, y: 50))
precondition(desktop.moved(from: CGPoint(x: 102, y: 50), pixels: (4, 0)) == CGPoint(x: 104, y: 50))
precondition(desktop.moved(from: CGPoint(x: 199, y: 50), pixels: (9999, 0)) == CGPoint(x: 199.5, y: 50))
print("PASS: 영역 제한, 화면 간 이동, 레티나 배율, 가장자리 반전")

let ratio = DPIConversion.ratio(current: 1600, target: 800)
precondition(ratio == 0.5 && DPIConversion.ratio(current: nil, target: 800) == nil && DPIConversion.ratio(current: nil, target: 0) == 1)
print("PASS: DPI 변환")

var availability = SessionAvailability()
availability.set(.locked, blocked: true); availability.set(.sleep, blocked: true); availability.set(.sleep, blocked: false)
precondition(!availability.available)
availability.set(.locked, blocked: false)
precondition(availability.available)
precondition(LeagueGame.matches(bundleID: "com.riotgames.LeagueofLegends.GameClient", executable: "LeagueofLegends"))
precondition(!LeagueGame.matches(bundleID: "com.riotgames.LeagueofLegends.LeagueClientUx", executable: "LeagueClientUx"))
// 롤 속도: 50은 윈도우 가운데(10), 40은 11단계 중 5번째(8), 35는 7.
precondition([0, 5, 35, 40, 50, 53, 100].map(LeagueGame.sensitivity) == [1, 1, 7, 8, 10, 11, 20])
precondition(LeagueGame.snapped(52) == 50 && LeagueGame.snapped(-3) == 0 && LeagueGame.snapped(400) == 100)
// 1600픽셀 너비의 이동은 맥 창 크기와 관계없이 창 전체를 가로질러야 합니다.
for width in [800.0, 1280, 1600] {
    let scale = LeagueGame.pixelsPerPoint(windowsWidth: 1600, windowWidth: width)
    let wide = PointerArea.region(CGRect(x: 0, y: 0, width: 5000, height: 5000), scaleX: scale, scaleY: scale)
    near(wide.moved(from: .zero, pixels: (1600, 0)).x, width, 0.0001)
}
let game = GameCursorArea.make(window: CGRect(x: 100, y: 200, width: 800, height: 600), screen: CursorScreen(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), scaleX: 1, scaleY: 1))!
precondition(game.bounds == CGRect(x: 102, y: 230, width: 796, height: 568))
print("PASS: 잠금/잠자기, 게임 판별, 롤 배율, 게임 창 영역")
let cmd = NSEvent.ModifierFlags.command.rawValue, opt = NSEvent.ModifierFlags.option.rawValue, shift = NSEvent.ModifierFlags.shift.rawValue
precondition(Shortcut.standard.label == "⌘ Esc" && Shortcut.standard.problem == nil)
precondition(Shortcut(keyCode: 46, modifiers: cmd | opt).label == "⌥⌘ M" && Shortcut(keyCode: 46, modifiers: cmd | opt).problem == nil)
precondition(Shortcut(keyCode: 46, modifiers: 0).problem != nil && Shortcut(keyCode: 46, modifiers: shift).problem != nil)
precondition(Shortcut(keyCode: 12, modifiers: cmd).problem != nil) // ⌘Q
precondition(Shortcut(keyCode: 96, modifiers: 0).label.hasSuffix("F5") && Shortcut(keyCode: 96, modifiers: 0).problem == nil)
precondition(try! JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(Shortcut.standard)) == .standard)
print("PASS: 단축키 이름, 허용 규칙, 저장")
print("ALL TESTS PASSED")
