import CoreGraphics
import Foundation

/// macOS가 모델별로 해상도를 더 읽어 들이는 파일.
///
/// 제조사와 제품 번호로 찾으므로 같은 모델인 모니터에 모두 적용된다. macOS는 모니터가 연결될 때마다 다시 읽는다.
struct ResolutionFile {
    let vendor: UInt32
    let product: UInt32
    var folder = "/Library/Displays/Contents/Resources/Overrides"

    private static let sizesKey = "scale-resolutions"

    var name: String { String(format: "DisplayVendorID-%x/DisplayProductID-%x", vendor, product) }
    private var path: String { "\(folder)/\(name)" }
    private var parent: String { "\(folder)/\(String(format: "DisplayVendorID-%x", vendor))" }

    /// 지금 파일의 내용. 파일이 없으면 nil.
    var contents: Data? { FileManager.default.contents(atPath: path) }

    /// 패널 비율을 지키면서 절반부터 8분의 7까지, 너비가 80 안팎씩 커지는 HiDPI 크기들.
    ///
    /// M4 계열은 4K 모니터에서 3360 × 1890보다 큰 HiDPI를 받아 주지 않는다고 알려져 있어 거기까지만 만든다.
    static func sizes(for panel: EDID.Timing) -> [ScreenMode.Size] {
        var (divisor, rest) = (panel.width, panel.height)
        while rest != 0 { (divisor, rest) = (rest, divisor % rest) }
        let (width, height) = (panel.width / divisor, panel.height / divisor)
        let step = max(Int((80 / Double(width)).rounded()), 1)
        return stride(from: (divisor + 1) / 2, through: divisor * 7 / 8, by: step).map {
            ScreenMode.Size(width: width * $0, height: height * $0, hiDPI: true)
        }
    }

    /// 크기를 더한 새 내용. 이미 적혀 있던 것은 그대로 둔다.
    func contents(adding sizes: [ScreenMode.Size]) throws -> Data {
        // macOS는 먼저 찾은 파일 하나만 읽는다. 새로 만들 때 Apple이 이 모델에 맞춰 둔 내용이 가려지지 않도록 이어받는다.
        let base = contents
            ?? FileManager.default.contents(atPath: "/System/Library/Displays/Contents/Resources/Overrides/\(name)")
        var values = base.flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        } ?? [:]
        let known = values[Self.sizesKey] as? [Any] ?? []
        let entries = Set(known.compactMap { $0 as? Data })
        values[Self.sizesKey] = known + sizes.map(Self.entry).filter { !entries.contains($0) }
        values["DisplayVendorID"] = vendor
        values["DisplayProductID"] = product
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    /// 항목 하나는 실제로 그릴 픽셀 수를 적은 8바이트다. HiDPI는 보이는 크기의 두 배로 그린다.
    private static func entry(_ size: ScreenMode.Size) -> Data {
        Data([size.width * 2, size.height * 2].flatMap { pixels in
            withUnsafeBytes(of: UInt32(pixels).bigEndian) { Array($0) }
        })
    }

    /// 내용을 쓰는 셸 명령. 쓰다가 끊겨도 반쪽짜리 파일이 남지 않도록 다 쓴 뒤 이름을 바꾼다.
    func writeCommand(_ data: Data) -> String {
        "umask 022 && mkdir -p '\(parent)'"
            + " && echo '\(data.base64EncodedString())' | base64 -D > '\(path).new' && mv -f '\(path).new' '\(path)'"
    }

    /// 원래 내용으로 되돌리는 셸 명령. 원래 파일이 없었으면 지운다.
    func restoreCommand(_ original: Data) -> String {
        guard original.isEmpty else { return writeCommand(original) }
        return "rm -f '\(path)' && { rmdir '\(parent)' 2>/dev/null || true; }"
    }
}

extension ResolutionFile {
    init(_ display: Display) {
        self.init(vendor: CGDisplayVendorNumber(display.displayID), product: CGDisplayModelNumber(display.displayID))
    }
}

/// 관리자 암호를 물은 뒤 셸 명령을 실행한다.
enum Administrator {
    /// 사용자가 암호 창에서 취소하면 false를 돌려준다.
    static func run(_ command: String, reason: String) async throws -> Bool {
        let process = Process()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "on run {theCommand, theReason}",
            "-e", "do shell script theCommand with prompt theReason with administrator privileges",
            "-e", "end run", command, reason,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        if process.terminationStatus == 0 { return true }
        let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        // -128은 사용자가 취소했다는 뜻의 AppleScript 오류 번호다.
        if detail.contains("(-128)") { return false }
        throw DisplayError(errorDescription: "해상도 목록을 바꾸지 못했습니다. \(detail.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
}
