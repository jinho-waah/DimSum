import XCTest
@testable import DisplayCore

final class ScreenRelayTests: XCTestCase {
    private let mac = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    private let pad = CGSize(width: 1366, height: 1024)

    func testSizesFollowThePanelAndTheChosenDirection() {
        let pixels = CGSize(width: 2732, height: 2048)
        XCTAssertEqual(
            RelayConfig.size(for: pixels, turned: false, scale: 1), .init(width: 1366, height: 1024, hiDPI: true))
        XCTAssertEqual(
            RelayConfig.size(for: pixels, turned: true, scale: 1), .init(width: 1024, height: 1366, hiDPI: true))
        XCTAssertEqual(
            RelayConfig.size(for: pixels, turned: true, scale: 1.5), .init(width: 1536, height: 2049, hiDPI: true))
        XCTAssertEqual(
            RelayConfig.size(for: pixels, turned: false, scale: 0.75), .init(width: 1025, height: 768, hiDPI: true))
    }

    func testOnlyAChangedShapeIsActiveAndEachShapeIsItsOwnScreen() {
        var config = RelayConfig(number: 1)
        XCTAssertFalse(config.isActive, "가로에 원래 크기면 할 일이 없다")
        let plain = config.serial
        config.rotation = 90
        XCTAssertTrue(config.isActive)
        let turned = config.serial
        config.rotation = 270
        XCTAssertEqual(config.serial, turned, "반대로 돌린 것은 같은 모양의 화면이다")
        config.scale = 1.25
        let larger = config.serial
        config.rotation = 0
        XCTAssertTrue(config.isActive, "가로여도 크기를 바꿨으면 옮겨 보여준다")
        let other = RelayConfig(rotation: 90, scale: 1, number: 2).serial
        XCTAssertEqual(Set([plain, turned, larger, config.serial, other]).count, 5)
    }

    func testRelayTakesThePlaceAndKeepsTheFacingEdge() {
        let size = CGSize(width: 1024, height: 1366)
        // Mac 왼쪽에 있었으면 오른쪽 변을 그대로 Mac에 붙인다.
        let left = CGRect(origin: CGPoint(x: -1366, y: 93), size: pad)
        XCTAssertEqual(RelayConfig.origin(for: size, replacing: left, among: [mac]), CGPoint(x: -1024, y: 93))
        // 위에 있었으면 아랫변을 붙인다.
        let above = CGRect(origin: CGPoint(x: 181, y: -1024), size: pad)
        XCTAssertEqual(RelayConfig.origin(for: size, replacing: above, among: [mac]), CGPoint(x: 181, y: -1366))
        // 오른쪽이나 아래에 있었으면 자리가 그대로다.
        let right = CGRect(origin: CGPoint(x: 1728, y: 0), size: pad)
        XCTAssertEqual(RelayConfig.origin(for: size, replacing: right, among: [mac]), right.origin)
        let below = CGRect(origin: CGPoint(x: 0, y: 1117), size: pad)
        XCTAssertEqual(RelayConfig.origin(for: size, replacing: below, among: [mac]), below.origin)
        // 끄면 보여주던 화면이 제자리로 돌아온다.
        let relay = CGRect(origin: CGPoint(x: -1024, y: 93), size: size)
        XCTAssertEqual(RelayConfig.origin(for: pad, replacing: relay, among: [mac]), left.origin)
        XCTAssertEqual(RelayConfig.origin(for: size, replacing: left, among: []), left.origin)
    }

    func testShownScreenWaitsAtACornerAwayFromTheOthers() {
        let relay = CGRect(x: -1024, y: 93, width: 1024, height: 1366)
        let corner = RelayConfig.corner(for: pad, beside: relay, among: [mac])
        XCTAssertEqual(corner, CGPoint(x: -2390, y: 1459))
        XCTAssertTrue(RelayConfig.isTuckedAway(CGRect(origin: corner, size: pad), among: [mac, relay]))
        // 화면이 둘뿐이면 가상 화면의 모서리 어디든 된다.
        let alone = RelayConfig.corner(for: pad, beside: relay, among: [])
        XCTAssertTrue(RelayConfig.isTuckedAway(CGRect(origin: alone, size: pad), among: [relay]))

        // 변을 맞대거나 겹치면 포인터가 넘어갈 수 있다.
        XCTAssertFalse(RelayConfig.isTuckedAway(CGRect(origin: CGPoint(x: -1366, y: 93), size: pad), among: [mac]))
        XCTAssertFalse(RelayConfig.isTuckedAway(CGRect(origin: CGPoint(x: 100, y: 100), size: pad), among: [mac]))
        XCTAssertTrue(RelayConfig.isTuckedAway(CGRect(origin: CGPoint(x: 1728, y: 1117), size: pad), among: [mac]))
        XCTAssertTrue(RelayConfig.isTuckedAway(CGRect(origin: CGPoint(x: 5000, y: 0), size: pad), among: [mac]))
    }
}
