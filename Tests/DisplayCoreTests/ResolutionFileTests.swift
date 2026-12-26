import XCTest
@testable import DisplayCore

final class ResolutionFileTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        // 셸 명령의 따옴표까지 확인하도록 이름에 공백을 넣는다.
        folder = FileManager.default.temporaryDirectory.appending(path: "DimSum test \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testSizesFillTheRangeAndKeepThePanelRatio() {
        let sizes = ResolutionFile.sizes(for: panel(3840, 2160))
        XCTAssertEqual(sizes.count, 19)
        XCTAssertEqual(sizes.first, .init(width: 1920, height: 1080, hiDPI: true))
        XCTAssertEqual(sizes.last, .init(width: 3360, height: 1890, hiDPI: true))
        for (width, height) in [(3840, 2160), (2560, 1440), (3440, 1440), (2560, 1600), (5120, 1440)] {
            let sizes = ResolutionFile.sizes(for: panel(width, height))
            XCTAssertGreaterThan(sizes.count, 5)
            for size in sizes {
                XCTAssertEqual(size.width * height, size.height * width, "\(width)×\(height)에서 비율이 어긋난 \(size)")
                XCTAssertTrue((width / 2...width * 7 / 8).contains(size.width))
            }
        }
    }

    func testAddingSizesKeepsWhatWasThere() throws {
        // BetterDisplay가 만든 파일과 Apple이 만든 파일에는 길이가 다른 항목이 섞여 있다.
        let old: [Any] = [Data([0, 0, 0x0F, 0, 0, 0, 0x08, 0x70]), Data([0, 0, 0x14, 0, 0, 0, 0x0B, 0x40, 0, 0, 0, 9, 0, 0x20, 0, 0]), 7]
        try write(["DisplayProductName": "원래 이름", "scale-resolutions": old])
        let sizes = [(1920, 1080), (3360, 1890)].map { ScreenMode.Size(width: $0.0, height: $0.1, hiDPI: true) }
        let values = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: file.contents(adding: sizes), format: nil) as? [String: Any])
        XCTAssertEqual(values["DisplayProductName"] as? String, "원래 이름")
        XCTAssertEqual(values["DisplayVendorID"] as? Int, 0x5E3)
        XCTAssertEqual(values["DisplayProductID"] as? Int, 0xB422)
        // 3840×2160은 이미 있으므로 6720×3780만 늘어난다.
        let added = Data([0, 0, 0x1A, 0x40, 0, 0, 0x0E, 0xC4])
        XCTAssertEqual(values["scale-resolutions"] as? NSArray, (old + [added]) as NSArray)
    }

    func testCommandsWriteAndRestoreTheFile() throws {
        XCTAssertNil(file.contents)
        let made = try file.contents(adding: ResolutionFile.sizes(for: panel(3840, 2160)))
        XCTAssertEqual(try run(file.writeCommand(made)), 0)
        XCTAssertEqual(file.contents, made)
        let path = folder.appending(path: file.name).path
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o644)

        // 원래 파일이 없었으면 폴더까지 치우고, 두 번 지워도 실패하지 않는다.
        for _ in 0..<2 { XCTAssertEqual(try run(file.restoreCommand(Data())), 0) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])

        let original = Data("원래 내용 'quote' $HOME".utf8)
        XCTAssertEqual(try run(file.writeCommand(made)), 0)
        XCTAssertEqual(try run(file.restoreCommand(original)), 0)
        XCTAssertEqual(file.contents, original)
    }

    func testRestoringLeavesOtherModelsAlone() throws {
        let other = ResolutionFile(vendor: 0x5E3, product: 1, folder: folder.path)
        XCTAssertEqual(try run(other.writeCommand(Data("다른 모델".utf8))), 0)
        XCTAssertEqual(try run(file.writeCommand(Data("이 모델".utf8))), 0)
        XCTAssertEqual(try run(file.restoreCommand(Data())), 0)
        XCTAssertNil(file.contents)
        XCTAssertEqual(other.contents, Data("다른 모델".utf8))
    }

    /// U27G4의 제조사와 제품 번호.
    private var file: ResolutionFile { ResolutionFile(vendor: 0x5E3, product: 0xB422, folder: folder.path) }

    private func panel(_ width: Int, _ height: Int) -> EDID.Timing { .init(width: width, height: height, refresh: 60) }

    private func write(_ values: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        XCTAssertEqual(try run(file.writeCommand(data)), 0)
    }

    private func run(_ command: String) throws -> Int32 {
        let shell = try Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", command])
        shell.waitUntilExit()
        return shell.terminationStatus
    }
}
