import CoreGraphics

/// 감마 테이블을 바꿔 화면을 어둡게 하거나 색을 조정한다.
/// macOS는 앱이 끝나면 원래 테이블로 되돌리므로, 앱이 꺼져도 화면이 어두운 채로 남지 않는다.
struct ScreenDimmer {
    private typealias Table = [[CGGammaValue]]

    let displayID: CGDirectDisplayID
    private var original: Table?
    private var applied: Table?

    init(displayID: CGDirectDisplayID) { self.displayID = displayID }

    mutating func apply(dim: Double, image: ImageAdjustments) -> Bool {
        let neutral = dim == 1 && image.isNeutral
        guard let current = read() else { return neutral }
        // 지금 테이블이 우리가 넣은 것이 아니면(색상 프로필 변경, 잠자기 해제 등) 그것을 새 원본으로 삼는다.
        if applied.map({ Self.matches($0, current) }) != true {
            original = current
            applied = nil
        }
        guard let original, !neutral || applied != nil else { return true }
        guard write(neutral ? original : image.table(from: original, dim: dim)) else { return false }
        applied = neutral ? nil : read()
        return true
    }

    private func read() -> Table? {
        let capacity = CGDisplayGammaTableCapacity(displayID)
        guard capacity > 0 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity)), green = red, blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(displayID, capacity, &red, &green, &blue, &count) == .success,
              count > 0 else { return nil }
        return [red, green, blue].map { Array($0.prefix(Int(count))) }
    }

    private func write(_ table: Table) -> Bool {
        CGSetDisplayTransferByTable(
            displayID, UInt32(table[0].count), table[0], table[1], table[2]) == .success
    }

    private static func matches(_ a: Table, _ b: Table) -> Bool {
        a[0].count == b[0].count && zip(a.joined(), b.joined()).allSatisfy { abs($0 - $1) < 0.002 }
    }
}
