import XCTest
@testable import DisplayCore

final class LayoutMemoryTests: XCTestCase {
    private let wide = ScreenMode(size: .init(width: 1728, height: 1117, hiDPI: true), refresh: 120)
    private let pad = ScreenMode(size: .init(width: 1366, height: 1024, hiDPI: true), refresh: 60)

    func testEachCombinationKeepsItsOwnLayout() {
        var memory = LayoutMemory()
        let alone = ["mac": Placement(x: 0, y: 0, mode: wide)]
        let withPad = ["mac": Placement(x: 0, y: 0, mode: wide), "pad": Placement(x: -1366, y: 93, mode: pad)]
        memory.remember(alone)
        memory.remember(withPad)
        XCTAssertEqual(memory.layout(for: ["mac"]), alone)
        XCTAssertEqual(memory.layout(for: ["pad", "mac"]), withPad, "화면을 찾은 순서와 상관없이 같은 조합이다")
        XCTAssertNil(memory.layout(for: ["mac", "monitor"]), "기억한 적 없는 조합은 보호하지 않는다")

        // iPad를 붙인 채로 배치를 바꿔도 MacBook만 쓸 때의 기억은 그대로다.
        var moved = withPad
        moved["pad"]?.x = 1728
        memory.remember(moved)
        XCTAssertEqual(memory.layout(for: ["mac", "pad"]), moved)
        XCTAssertEqual(memory.layout(for: ["mac"]), alone)
    }

    func testOldSingleLayoutIsCarriedOver() {
        let old = ["a": Placement(x: 0, y: 0, mode: wide), "b": Placement(x: 1728, y: 0, mode: wide)]
        XCTAssertEqual(LayoutMemory(carryingOver: old).layout(for: ["b", "a"]), old)
        XCTAssertEqual(LayoutMemory(carryingOver: nil), LayoutMemory())
        XCTAssertNil(LayoutMemory(carryingOver: [:]).layout(for: []), "화면이 없는 배치는 기억하지 않는다")
    }

    func testSurvivesSavingAndLoading() throws {
        var memory = LayoutMemory()
        memory.remember(["mac": Placement(x: 0, y: 0, mode: wide)])
        memory.remember(["mac": Placement(x: 0, y: 0, mode: nil), "pad": Placement(x: -1366, y: 0, mode: pad)])
        let loaded = try JSONDecoder().decode(LayoutMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(loaded, memory)
    }
}
