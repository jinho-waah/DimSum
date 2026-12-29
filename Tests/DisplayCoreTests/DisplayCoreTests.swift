import CoreGraphics
import XCTest
@testable import DisplayCore

final class DisplayCoreTests: XCTestCase {
    func testDDCMessages() {
        XCTAssertEqual(DDCMessage.read(0x10), [0x82, 0x01, 0x10, 0xAC])
        XCTAssertEqual(DDCMessage.write(0x10, 50), [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
        // U27G4가 실제로 보낸 대비 50/100 응답.
        var reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x12, 0x00, 0x00, 0x64, 0x00, 0x32, 0xF0]
        let value = DDCMessage.parse(reply, for: 0x12)
        XCTAssertEqual(value?.current, 50)
        XCTAssertEqual(value?.maximum, 100)
        XCTAssertNil(DDCMessage.parse(reply, for: 0x10), "다른 항목의 응답을 밝기로 읽으면 안 된다")
        reply[9] = 0x33
        XCTAssertNil(DDCMessage.parse(reply, for: 0x12), "깨진 응답은 버려야 한다")
    }

    func testBrightnessSplitsBetweenBacklightAndSignal() {
        for percent in 10...100 {
            let value = Double(percent) / 100
            let parts = Brightness.split(value)
            XCTAssertTrue(parts.hardware == 0 || parts.software == 1)
            XCTAssertEqual(Brightness.join(hardware: parts.hardware, software: parts.software), value, accuracy: 0.0001)
        }
    }

    func testSteppingSnapsAndStaysInRange() {
        XCTAssertEqual(Brightness.stepped(from: 0.563, up: true), 0.60, accuracy: 0.0001)
        XCTAssertEqual(Brightness.stepped(from: 0.563, up: false), 0.55, accuracy: 0.0001)
        XCTAssertEqual(Brightness.stepped(from: 0.1, up: false), 0.1)
        XCTAssertEqual(Brightness.stepped(from: 1.0, up: true), 1.0)
        // 눈금 위의 모든 값에서 정확히 한 단계씩 움직여야 한다.
        for tick in 3...19 {
            let value = Double(tick) * 0.05
            XCTAssertEqual(Brightness.stepped(from: value, up: true), value + 0.05, accuracy: 0.0001)
            XCTAssertEqual(Brightness.stepped(from: value, up: false), value - 0.05, accuracy: 0.0001)
        }
    }

    func testDisplaysFollowPhysicalOrderAndKeepTheirNames() {
        let displays = [1, 2, 3].map { Display(id: "\($0)", displayID: $0, name: "U27G4 (\($0))") }
        let x: [CGDirectDisplayID: CGFloat] = [1: 0, 2: 1920, 3: -1080]
        let result = DisplayLayout.leftToRight(displays) { CGRect(x: x[$0]!, y: 0, width: 1080, height: 1080) }
        XCTAssertEqual(result.map(\.name), ["U27G4 (3)", "U27G4 (1)", "U27G4 (2)"])
    }

    func testReplugsKeepTheLimitButFailuresStopQuickly() {
        let start = Date()
        var replugged = AttemptLog()
        for count in 0..<6 {
            XCTAssertTrue(replugged.begin(at: start + Double(count)), "\(count + 1)번째 재연결")
            replugged.succeed()
        }
        XCTAssertFalse(replugged.begin(at: start + 10), "끝없이 깜빡이면 안 된다")
        XCTAssertTrue(replugged.begin(at: start + 700))
        var failing = AttemptLog()
        XCTAssertTrue(failing.begin(at: start))
        XCTAssertTrue(failing.begin(at: start + 1))
        XCTAssertFalse(failing.begin(at: start + 2))
    }

    func testInputListComesFromRealCapabilityStrings() {
        // 실제 U27G4 두 대의 응답 일부. 한 대는 괄호 안 끝에 공백이 있다.
        XCTAssertEqual(MonitorInput.parse(
            capabilities: "(prot(monitor)vcp(02 14(01 05 06 08 0B) 16 18 1A 52 60(0F 11 12) F8E112(00 01) 62))"),
            [0x0F, 0x11, 0x12])
        XCTAssertEqual(MonitorInput.parse(
            capabilities: "(prot(monitor)vcp(02 14(05 06 08 0B) 52 60(0F 11 12 ) 62 F8E181(0F 11 12 )))"),
            [0x0F, 0x11, 0x12])
        XCTAssertEqual(MonitorInput.parse(capabilities: "(vcp(10 12))"), [])
        XCTAssertEqual([0x0F, 0x11, 0x12].map(MonitorInput.name), ["DisplayPort 1", "HDMI 1", "HDMI 2"])
    }

    func testImageTableStaysValidAndNeutralKeepsOriginal() {
        let ramp = (0..<256).map { Float($0) / 255 }
        let base = [ramp, ramp.map { $0 * 0.9 }, ramp.map { $0 * $0 }]
        for (made, original) in zip(ImageAdjustments().table(from: base, dim: 1), base) {
            for (a, b) in zip(made, original) { XCTAssertEqual(a, b, accuracy: 0.0001) }
        }
        var extreme = ImageAdjustments()
        for sign in [-1.0, 1.0] {
            (extreme.temperature, extreme.gamma, extreme.contrast) = (sign, sign, sign * 0.5)
            XCTAssertTrue(extreme.table(from: base, dim: 0.2).joined().allSatisfy { (0...1).contains($0) })
        }
        var warm = ImageAdjustments(); warm.temperature = 0.5
        let table = warm.table(from: [ramp, ramp, ramp], dim: 1)
        XCTAssertGreaterThan(table[0][255], table[1][255])
        XCTAssertGreaterThan(table[1][255], table[2][255])
    }

    func testMediaKeyDecoding() {
        XCTAssertEqual(MediaKey.decode(0x0002_0A00)?.key, .brightnessUp)
        XCTAssertEqual(MediaKey.decode(0x0003_0A00)?.key, .brightnessDown)
        XCTAssertEqual(MediaKey.decode(0x0003_0A00)?.isDown, true)
        XCTAssertEqual(MediaKey.decode(0x0003_0B00)?.isDown, false)
        XCTAssertNil(MediaKey.decode(0x0010_0A00), "재생 키는 건드리지 않는다")
    }

    func testChangingMainKeepsRelativePositions() {
        let old: [CGDirectDisplayID: Placement] = [
            1: Placement(x: 0, y: 0), 2: Placement(x: 1920, y: -389), 3: Placement(x: -1080, y: -357)]
        let new = DisplaySystem.moved(old, main: 2)
        XCTAssertEqual(new[2], Placement(x: 0, y: 0))
        XCTAssertEqual(new[1], Placement(x: -1920, y: 389))
        XCTAssertEqual(new[3], Placement(x: -3000, y: 32))
    }

    func testResolutionChangeKeepsRefreshWhenPossible() {
        let big = ScreenMode.Size(width: 2560, height: 1440, hiDPI: true)
        let modes = [60, 120, 144].map { ScreenMode(size: big, refresh: $0) }
        XCTAssertEqual(DisplaySystem.preferred(big, refresh: 120, in: modes)?.refresh, 120)
        XCTAssertEqual(DisplaySystem.preferred(big, refresh: 75, in: modes)?.refresh, 144)
        XCTAssertNil(DisplaySystem.preferred(.init(width: 1, height: 1, hiDPI: false), refresh: 60, in: modes))
    }

    @MainActor
    func testFastDragSkipsIntermediateValuesAndEndsOnLast() async throws {
        let client = FakeClient()
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        await model.refresh()
        for tick in 0...40 {
            model.setAll(0.75 - Double(tick) * 0.0075)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await Task.sleep(for: .milliseconds(200))
        let values = await client.values, writes = await client.writes
        XCTAssertEqual(values.count, 3)
        for value in values.values { XCTAssertEqual(value, 0.45, accuracy: 0.0001) }
        XCTAssertLessThan(writes, 41 * 3)
        XCTAssertNil(model.errorMessage)
    }

    @MainActor
    func testOneFailedDisplayStaysVisibleAndShowsRealValue() async throws {
        let client = FakeClient(failing: "1")
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        await model.refresh()
        model.setAll(0.3)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNotNil(model.errorMessage)
        let shown = Dictionary(uniqueKeysWithValues: model.items.map { ($0.id, $0.value) })
        XCTAssertEqual(shown, ["1": 0.8, "2": 0.3, "3": 0.3])
    }

    @MainActor
    func testBrightnessKeyFollowsTheBuiltInScreenInsteadOfDimmingTwice() async throws {
        let client = FakeClient(builtIn: "1")
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        (model.followDuration, model.followInterval) = (0.15, .milliseconds(10))
        await model.refresh()
        // 밝기 키를 누르고 있어 macOS가 내장 화면을 두 단계 내리는 상황.
        await client.systemSets("1", to: 0.7375)
        XCTAssertTrue(model.followSystem())
        try await Task.sleep(for: .milliseconds(60))
        await client.systemSets("1", to: 0.675)
        XCTAssertTrue(model.followSystem())
        try await Task.sleep(for: .milliseconds(400))
        var values = await client.values
        XCTAssertEqual(values, ["1": 0.675, "2": 0.675, "3": 0.675])
        XCTAssertEqual(Set(model.items.map(\.value)), [0.675])

        // 따라가기가 끝난 뒤 다시 눌러도 따라가고, 다른 화면은 하한 아래로 내려가지 않는다.
        await client.systemSets("1", to: 0)
        XCTAssertTrue(model.followSystem())
        try await Task.sleep(for: .milliseconds(400))
        values = await client.values
        XCTAssertEqual(values, ["1": 0, "2": 0.1, "3": 0.1])
        let written = await client.written
        XCTAssertEqual(written, ["2", "3"], "macOS가 바꾼 화면에는 다시 쓰지 않는다")
    }

    @MainActor
    func testBrightnessKeyIsHandledHereWhenNoScreenFollowsTheSystem() async throws {
        let client = FakeClient()
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        await model.refresh()
        XCTAssertFalse(model.followSystem())
        try await Task.sleep(for: .milliseconds(100))
        let writes = await client.writes
        XCTAssertEqual(writes, 0)
    }

    @MainActor
    func testBrightnessChangedOutsideIsShownWithoutTouchingOtherScreens() async throws {
        let client = FakeClient(builtIn: "1")
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        await model.refresh()
        // 자동 밝기가 서서히 어둡게 하는 상황.
        for value in [0.75, 0.7, 0.65, 0.6] {
            await client.systemSets("1", to: value)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await wait { model.items.map(\.value) == [0.6, 0.8, 0.8] }
        let written = await client.written
        XCTAssertEqual(written, [], "보여 주기만 하고 어느 화면에도 쓰지 않는다")
    }

    @MainActor
    func testKeyStillMovesOtherScreensWhenTheChangeIsSeenFirst() async throws {
        let client = FakeClient(builtIn: "1")
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        (model.followDuration, model.followInterval) = (0.15, .milliseconds(10))
        await model.refresh()
        await client.systemSets("1", to: 0.7375)
        try await wait { model.items[0].value == 0.7375 }
        XCTAssertTrue(model.followSystem())
        try await wait { model.items.map(\.value) == [0.7375, 0.7375, 0.7375] }
    }

    @MainActor
    func testNumberDoesNotJumpBackWhileChangingItHere() async throws {
        // 쓴 뒤 잠깐은 옛 값이 읽히고, 이 앱이 쓴 것도 밖에서 바뀐 것처럼 신호로 돌아온다.
        let client = FakeClient(builtIn: "1", lag: .milliseconds(150))
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        await model.refresh()
        var shown: [Double] = []
        let watching = model.$items.sink { shown.append($0[0].value) }
        for tick in 1...40 {
            model.set(0.8 - Double(tick) * 0.01, for: "1")
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(700))
        watching.cancel()
        XCTAssertEqual(shown, shown.sorted(by: >), "한 번도 거꾸로 가지 않는다")
        XCTAssertEqual(try XCTUnwrap(shown.last), 0.4, accuracy: 0.0001)

        // 바꾸기를 마친 뒤에 밖에서 바뀐 것은 다시 따라간다.
        await client.systemSets("1", to: 0.5)
        try await wait { model.items[0].value == 0.5 }
    }

    @MainActor
    func testOutsideChangesAreFollowedAfterSleepAndReplug() async throws {
        // 내장 화면이 왼쪽, 가운데, 오른쪽 어디에 있어도 같다. [1, 3, 2]는 맥미니의 실제 배치다.
        for order in [[1, 2, 3], [1, 3, 2], [3, 1, 2], [3, 2, 1]] as [[CGDirectDisplayID]] {
            let client = FakeClient(builtIn: "1")
            let model = BrightnessModel(client: client, bounds: sideBySide(order))
            await model.refresh()
            XCTAssertEqual(model.items.map(\.id), order.map(String.init))
            // 덮개를 닫아 내장 화면이 사라지고, 등록해 둔 것도 끊긴다.
            await client.unplugBuiltIn()
            await model.refresh()
            XCTAssertEqual(model.items.map(\.id), order.filter { $0 != 1 }.map(String.init))
            await client.plugBuiltIn()
            await model.refresh()
            await client.systemSets("1", to: 0.35)
            try await wait { model.items.map(\.value) == order.map { $0 == 1 ? 0.35 : 0.8 } }
        }
    }

    @MainActor
    func testChangeDuringRefreshIsNotLost() async throws {
        let client = FakeClient(builtIn: "1", slowRead: "3")
        let model = BrightnessModel(client: client, bounds: sideBySide([1, 2, 3]))
        async let refreshed: Void = model.refresh()
        // 내장 화면은 이미 읽었고 느린 모니터를 읽는 중이다.
        try await Task.sleep(for: .milliseconds(100))
        await client.systemSets("1", to: 0.42)
        await refreshed
        try await wait { model.items.first?.value == 0.42 }
    }

    /// 이 Mac에 실제로 달린 모니터의 배치가 시험에 섞이지 않게, 왼쪽부터 이 순서로 놓인 것으로 친다.
    private func sideBySide(_ order: [CGDirectDisplayID]) -> (CGDirectDisplayID) -> CGRect {
        { id in CGRect(x: 1920 * (order.firstIndex(of: id) ?? 0) - 1080, y: 0, width: 1920, height: 1080) }
    }

    /// 밖에서 바뀐 밝기는 1초 안에 보여야 한다.
    @MainActor
    private func wait(line: UInt = #line, _ condition: () -> Bool) async throws {
        let end = Date() + 1
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), "1초 안에 바뀌지 않았다", line: line)
    }
}

private actor FakeClient: BrightnessControlling {
    var values: [String: Double] = ["1": 0.8, "2": 0.8, "3": 0.8]
    var writes = 0
    var written: Set<String> = []
    let failing: String?
    let builtIn: String?
    /// 쓴 밝기가 읽히기까지 걸리는 시간.
    let lag: Duration
    let slowRead: String?
    private var isPluggedIn = true
    private var changed: (@Sendable () -> Void)?

    init(failing: String? = nil, builtIn: String? = nil, lag: Duration = .zero, slowRead: String? = nil) {
        self.failing = failing
        self.builtIn = builtIn
        self.lag = lag
        self.slowRead = slowRead
    }

    func watchSystemBrightness(of display: Display, changed: @escaping @Sendable () -> Void) { self.changed = changed }

    func unplugBuiltIn() { (isPluggedIn, changed) = (false, nil) }

    func plugBuiltIn() { isPluggedIn = true }

    func followsSystemKeys(_ display: Display) -> Bool { display.id == builtIn }

    /// 밝기 키나 자동 밝기로 macOS가 직접 바꾼 것을 흉내 낸다.
    func systemSets(_ id: String, to value: Double) {
        values[id] = value
        if id == builtIn { changed?() }
    }

    func displays() -> [Display] {
        ["1", "2", "3"].filter { isPluggedIn || $0 != builtIn }.map { Display(id: $0, displayID: UInt32($0)!, name: "U27G4") }
    }

    func brightness(of display: Display) async throws -> Double {
        if display.id == slowRead { try await Task.sleep(for: .milliseconds(300)) }
        return values[display.id]!
    }

    func setBrightness(_ value: Double, of display: Display) async throws {
        writes += 1
        written.insert(display.id)
        // 실패가 먼저 끝나고 다른 모니터의 성공이 나중에 오는 순서를 재현한다.
        if display.id == failing { throw DisplayError(errorDescription: "응답 없음") }
        try await Task.sleep(for: .milliseconds(10))
        guard display.id == builtIn else { return values[display.id] = value }
        Task {
            changed?()
            try? await Task.sleep(for: lag)
            values[display.id] = value
            changed?()
        }
    }
}
