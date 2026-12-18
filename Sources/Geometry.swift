import Foundation
import CoreGraphics

/// 포인터가 움직일 수 있는 범위.
enum PointerArea: Equatable {
    case desktop([CursorScreen])
    case region(CGRect, scaleX: Double, scaleY: Double)

    func scale(at p: CGPoint) -> (x: Double, y: Double) {
        switch self {
        case .region(_, let sx, let sy): return (sx, sy)
        case .desktop(let screens):
            guard let s = screens.first(where: { $0.bounds.contains(p) }) ?? screens.first else { return (1, 1) }
            return (s.scaleX, s.scaleY)
        }
    }

    /// 범위를 벗어난 만큼은 바로 버립니다. 반대로 움직일 때 지체되지 않습니다.
    func clamp(_ p: CGPoint) -> CGPoint {
        switch self {
        case .region(let r, let sx, let sy): return Self.clamp(p, r, sx, sy)
        case .desktop(let screens):
            var best = p, distance = Double.infinity
            for s in screens where s.scaleX > 0 && s.scaleY > 0 && !s.bounds.isEmpty {
                let c = Self.clamp(p, s.bounds, s.scaleX, s.scaleY)
                let d = hypot(c.x - p.x, c.y - p.y)
                if d < distance { best = c; distance = d }
            }
            return best
        }
    }

    private static func clamp(_ p: CGPoint, _ r: CGRect, _ sx: Double, _ sy: Double) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX - 1/sx), y: min(max(p.y, r.minY), r.maxY - 1/sy))
    }

    func moved(from p: CGPoint, pixels: (x: Int, y: Int)) -> CGPoint {
        let s = scale(at: p)
        return clamp(CGPoint(x: p.x + Double(pixels.x)/s.x, y: p.y + Double(pixels.y)/s.y))
    }
}

/// CGEvent의 delta 필드는 정수만 담습니다. 잘린 소수점을 다음 이벤트로 넘깁니다.
struct DeltaCarry {
    private var rest = CGPoint.zero
    mutating func take(_ dx: Double, _ dy: Double) -> (x: Int64, y: Int64) {
        let tx = dx + rest.x, ty = dy + rest.y
        let x = tx.rounded(.towardZero), y = ty.rounded(.towardZero)
        rest = CGPoint(x: tx - x, y: ty - y)
        return (Int64(x), Int64(y))
    }
}

enum DPIConversion {
    static let valid = 1...57343
    /// target 0은 변환 없음입니다.
    static func ratio(current: Int?, target: Int) -> Double? {
        if target == 0 { return 1 }
        guard valid.contains(target), let current, valid.contains(current) else { return nil }
        return Double(target) / Double(current)
    }
}

enum LeagueGame {
    /// 윈도우용 롤은 인게임 마우스 속도(0~100)로 윈도우 포인터 속도(1~20)를 덮어씁니다. 5마다 한 칸이고 50이 가운데(10)입니다.
    static func sensitivity(_ speed: Int) -> Int { max(1, snapped(speed) / 5) }
    static func snapped(_ speed: Int) -> Int { Int((Double(min(100, max(0, speed))) / 5).rounded()) * 5 }
    /// 윈도우 화면의 1픽셀이 맥 게임 창에서 차지하는 비율을 맞춥니다. 창 너비 1pt에 해당하는 윈도우 픽셀 수입니다.
    static func pixelsPerPoint(windowsWidth: Int, windowWidth: Double) -> Double { Double(windowsWidth) / max(1, windowWidth) }
    static func matches(bundleID: String?, executable: String?) -> Bool {
        bundleID == "com.riotgames.LeagueofLegends.GameClient" && executable == "LeagueofLegends"
    }
}
