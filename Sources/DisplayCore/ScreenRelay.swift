import CoreGraphics
import Foundation

/// iPad처럼 스스로 돌리거나 해상도를 바꾸지 못하는 화면을 다른 방향이나 크기로 쓰기 위한 설정.
/// 원하는 모양의 가상 화면을 만들고, 그 내용을 이 화면에 가득 차게 옮겨 보여준다.
public struct RelayConfig: Equatable, Codable, Sendable {
    /// 고를 수 있는 크기. 화면의 픽셀과 2:1로 맞는 크기를 1로 본 배율이고, 클수록 넓게 쓴다.
    public static let scales = [0.75, 0.875, 1, 1.125, 1.25, 1.5]

    /// 내용을 시계 방향으로 돌리는 각도. 0이면 돌리지 않고, 화면을 왼쪽으로 돌려 세웠으면 90, 오른쪽이면 270.
    public var rotation = 0
    public var scale = 1.0
    /// 화면마다 하나씩 받는 번호. 가상 화면의 일련번호를 만드는 데 쓴다.
    let number: UInt32

    /// 돌리지도 않고 크기도 그대로면 화면을 원래대로 쓰면 되므로 아무것도 하지 않는다.
    public var isActive: Bool { rotation != 0 || scale != 1 }

    var isTurned: Bool { rotation % 180 != 0 }

    /// 가상 화면의 일련번호. 번호가 같으면 macOS가 같은 화면으로 알아보므로 모양마다 다르게 준다.
    var serial: UInt32 {
        let shape = (Self.scales.firstIndex(of: scale) ?? 0) * 2 + (isTurned ? 1 : 0)
        return 50_000 + number * 100 + UInt32(shape)
    }

    /// 가상 화면의 크기. `pixels`는 보여줄 화면의 픽셀 크기다.
    static func size(for pixels: CGSize, turned: Bool, scale: Double) -> ScreenMode.Size {
        let width = turned ? pixels.height : pixels.width, height = turned ? pixels.width : pixels.height
        return ScreenMode.Size(
            width: Int((width / 2 * scale).rounded()), height: Int((height / 2 * scale).rounded()), hiDPI: true)
    }

    // MARK: 배치

    /// `old` 자리를 `size` 크기의 화면이 물려받을 때 놓일 곳. 다른 화면과 맞닿아 있던 변을 그대로 맞댄다.
    static func origin(for size: CGSize, replacing old: CGRect, among others: [CGRect]) -> CGPoint {
        let rest = others.reduce(CGRect.null) { $0.union($1) }
        var origin = old.origin
        guard !rest.isNull else { return origin }
        if old.maxX <= rest.minX { origin.x = old.maxX - size.width }
        if old.maxY <= rest.minY { origin.y = old.maxY - size.height }
        return origin
    }

    /// 가상 화면(`relay`)의 내용을 받아 보여주기만 하는 화면이 비켜 있을 곳.
    /// 가상 화면의 모서리에만 닿게 해서 포인터가 그쪽으로 넘어가지 않게 한다.
    static func corner(for size: CGSize, beside relay: CGRect, among others: [CGRect]) -> CGPoint {
        let corners = [
            CGPoint(x: relay.maxX, y: relay.maxY), CGPoint(x: relay.maxX, y: relay.minY - size.height),
            CGPoint(x: relay.minX - size.width, y: relay.maxY),
            CGPoint(x: relay.minX - size.width, y: relay.minY - size.height),
        ]
        let rest = others.reduce(CGRect.null) { $0.union($1) }
        guard !rest.isNull else { return corners[0] }
        // 다른 화면과 변을 맞대지 않는 모서리 중 가장 먼 곳을 고른다.
        func distance(_ corner: CGPoint) -> CGFloat {
            hypot(corner.x + size.width / 2 - rest.midX, corner.y + size.height / 2 - rest.midY)
        }
        let free = corners.filter { isTuckedAway(CGRect(origin: $0, size: size), among: others) }
        return free.max { distance($0) < distance($1) } ?? corners.max { distance($0) < distance($1) } ?? corners[0]
    }

    /// 화면이 다른 어느 화면과도 변을 맞대고 있지 않은지. 모서리만 닿아 있으면 포인터가 넘어오지 못한다.
    static func isTuckedAway(_ frame: CGRect, among others: [CGRect]) -> Bool {
        !others.contains { other in
            let sharedX = min(frame.maxX, other.maxX) - max(frame.minX, other.minX)
            let sharedY = min(frame.maxY, other.maxY) - max(frame.minY, other.minY)
            // 한쪽으로는 겹치고 다른 쪽으로는 닿거나 겹쳐 있으면 변을 맞댄 것이다.
            return (sharedX > 0 && sharedY >= 0) || (sharedY > 0 && sharedX >= 0)
        }
    }
}

/// 지금 옮겨 보여주고 있는 화면 하나. `source`(가상 화면)의 내용을 `target`에 보여줘야 한다.
public struct RelayLink: Identifiable, Equatable, Sendable {
    /// 보여줄 화면의 UUID.
    public let id: String
    public let source: CGDirectDisplayID
    public let target: CGDirectDisplayID
    public var rotation: Int
    let serial: UInt32
}
