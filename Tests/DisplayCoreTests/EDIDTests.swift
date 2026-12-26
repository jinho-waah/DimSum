import XCTest
@testable import DisplayCore

final class EDIDTests: XCTestCase {
    /// DisplayPort로 연결한 U27G4의 실제 사양표. 일련번호만 지웠다.
    private let displayPort = bytes("""
        00ffffffffffff0005e322b40000000027240104b53c22783fa525ae4f44a6240f5054bfef00d1c081803168317c4568
        457c6168617c50d000a0f0703e8030588a00544f2100001a000000ff00544553540a2020202020202020000000fc0055
        323747340a20202020202020000000fd0c30a0696996010a20202020202002c8020332f14c0103051404131f12021190
        3f2309070783010000e305e301e606070166661f6d1a0000020130a0000000000000a36600a0f0701f8030203500544f
        2100001a65e7006aa0a0675008209804544f2100001a70c200a0a0a0555030203500544f2100001e4d6c80a070703e80
        30203a00544f2100001a00000000002b70127903000301647f230284ff0e9f002f801f006f081d0007000900f2070204
        ff0e3f015f807f006f083d000700090004a40104ff0e9f002f803f006f084f0007000900305b0104ff0e9f002f803f00
        6f083d000200040064040104ff0e9f002f803f006f083d00020004000000000000000000000000000000000000009490
        """)
    /// HDMI로 연결한 U27G4의 실제 사양표.
    private let hdmi = bytes("""
        00ffffffffffff0005e322b4000000002c230103803c22782ea525ae4f44a6240f5054bfef00d1c081803168317c4568
        457c6168617c50d000a0f0703e8030588a00544f2100001a000000ff00544553540a2020202020202020000000fc0055
        323747340a20202020202020000000fd0830781e198c000a20202020202001de020355f14f9004031f1301125d5e5f60
        613f757623090707830100006d030c00100038442000600102036dd85dc401788063023078c3641de305e301e30f006c
        e606070166661f6d1a000002013090e6000000000070c200a0a0a0555030203500544f2100001e4d6c80a070703e8030
        203a00544f2100001a00000000000053
        """)

    func testReadsRealTimings() throws {
        let edid = try XCTUnwrap(EDID(displayPort))
        XCTAssertEqual(edid.maximumRefresh, 160)
        XCTAssertEqual(refreshes(edid, 3840), [30, 60, 75, 100, 120, 144, 160])
        XCTAssertEqual(try XCTUnwrap(EDID(hdmi)).maximumRefresh, 120)
        for bytes in [displayPort, hdmi] {
            let panel = try XCTUnwrap(EDID(bytes)?.panel)
            XCTAssertEqual([panel.width, panel.height], [3840, 2160])
        }
    }

    func testLimitRemovesOnlyFasterModes() throws {
        let original = try XCTUnwrap(EDID(displayPort))
        let limited = try XCTUnwrap(original.limited(to: 120))
        XCTAssertEqual(limited.maximumRefresh, 120)
        XCTAssertEqual(refreshes(limited, 3840), [30, 60, 75, 100, 120])
        XCTAssertEqual(refreshes(limited, 2560), [120])
        XCTAssertEqual(limited.bytes.count, original.bytes.count)
        // 제조사, 제품, 일련번호, 이름이 그대로여야 macOS가 같은 모니터로 알아본다.
        XCTAssertEqual(limited.bytes[0..<54], original.bytes[0..<54])
        XCTAssertEqual(limited.bytes[90..<108], original.bytes[90..<108])
        // DisplayID 구역에는 자체 체크섬이 하나 더 있다.
        XCTAssertEqual(limited.bytes[257...382].reduce(0, &+), 0)
        XCTAssertEqual(limited.limited(to: 120), limited, "두 번 적용해도 같아야 한다")
        XCTAssertEqual(try XCTUnwrap(original.limited(to: 144)).maximumRefresh, 144)
    }

    func testRefusesUnsafeInput() throws {
        let edid = try XCTUnwrap(EDID(displayPort))
        XCTAssertNil(edid.limited(to: 60), "번호로 적힌 모드를 걸러낼 수 없는 상한은 거부한다")
        XCTAssertNil(edid.limited(to: 130), "그 주사율의 최대 해상도 모드가 없으면 거부한다")
        for index in displayPort.indices {
            var broken = displayPort
            broken[index] ^= 0x01
            XCTAssertNil(EDID(broken))
        }
        XCTAssertNil(EDID([]))
        XCTAssertNil(EDID(Array(displayPort.prefix(256))))
    }

    private func refreshes(_ edid: EDID, _ width: Int) -> [Int] {
        Array(Set(edid.timings.filter { $0.width == width }.map { Int($0.refresh.rounded()) })).sorted()
    }

    private static func bytes(_ hex: String) -> [UInt8] {
        let digits = Array(hex.filter(\.isHexDigit))
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...($0 + 1)]), radix: 16)! }
    }
}
