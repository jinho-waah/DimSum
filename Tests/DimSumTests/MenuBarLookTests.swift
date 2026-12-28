import AppKit
import XCTest
@testable import DimSum

@MainActor
final class MenuBarLookTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "DimSumTests-\(UUID().uuidString)")
    private var file: URL { folder.appending(path: "local.dimsum/menubar.png") }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testFileFollowsWhatTheMenuBarShows() async throws {
        let button = NSStatusBarButton()
        let look = MenuBarLook(button: button, file: file)
        // 켜진 직후에는 숫자가 없고, 숫자를 끄면 다시 아이콘만 남는다.
        for text in ["", " 100%", " 55%\u{2007}", ""] {
            look.show(text)
            XCTAssertEqual(button.title, text)
            let expected = try XCTUnwrap(MenuBarLook.png(text))
            try await wait { (try? Data(contentsOf: self.file)) == expected }
        }
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["menubar.png"],
            "쓰다 만 파일이 남지 않는다")
    }

    func testSameLookIsNotWrittenAgain() async throws {
        let saves = Saves()
        let look = MenuBarLook(button: NSStatusBarButton()) { saves.add($0) }
        for _ in 0..<5 {
            look.show(" 70%\u{2007}")
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(saves.all.count, 1)
    }

    func testFastChangesKeepOnlyTheLastWithoutWaiting() async throws {
        let saves = Saves()
        let look = MenuBarLook(button: NSStatusBarButton()) {
            Thread.sleep(forTimeInterval: 0.2) // 느린 디스크
            saves.add($0)
        }
        let start = ContinuousClock.now
        for value in 0...100 { look.show(" \(value)%") }
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(200), "쓰기를 기다리지 않는다")

        let last = try XCTUnwrap(MenuBarLook.png(" 100%"))
        try await wait { saves.all.last == last }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(saves.all.last, last)
        XCTAssertLessThanOrEqual(saves.all.count, 2, "쓰는 동안 지나간 값은 건너뛴다")
    }

    func testFailedSaveIsTriedAgain() async throws {
        let saves = Saves()
        let look = MenuBarLook(button: NSStatusBarButton()) {
            saves.add($0)
            if saves.all.count == 1 { throw CocoaError(.fileWriteOutOfSpace) }
        }
        look.show(" 70%\u{2007}")
        try await wait { saves.all.count == 1 }
        look.show(" 70%\u{2007}")
        try await wait { saves.all.count == 2 }
    }

    func testPictureIsLightWithoutBackgroundAtDoubleSize() throws {
        let picture = try XCTUnwrap(MenuBarLook.png(" 100%").flatMap(NSBitmapImageRep.init(data:)))
        XCTAssertEqual(picture.pixelsHigh, 44)
        XCTAssertEqual(picture.size.height, 22)
        XCTAssertEqual(picture.colorAt(x: 0, y: 0)?.alphaComponent, 0)
        var brightest = 0.0
        for y in 0..<picture.pixelsHigh {
            for x in 0..<picture.pixelsWide {
                guard let color = picture.colorAt(x: x, y: y), color.alphaComponent > 0.5 else { continue }
                XCTAssertGreaterThan(color.redComponent, 0.95)
                brightest = max(brightest, color.alphaComponent)
            }
        }
        XCTAssertEqual(brightest, 0.9, accuracy: 0.01)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), "3초 안에 바뀌지 않았다")
    }
}

private final class Saves: @unchecked Sendable {
    private let lock = NSLock()
    private var saves: [Data] = []
    var all: [Data] { lock.withLock { saves } }
    func add(_ png: Data) { lock.withLock { saves.append(png) } }
}
