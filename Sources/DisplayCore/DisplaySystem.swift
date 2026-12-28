import CoreGraphics
import Foundation

public struct ScreenMode: Hashable, Codable, Sendable {
    public struct Size: Hashable, Codable, Sendable {
        public let width: Int
        public let height: Int
        public let hiDPI: Bool

        public init(width: Int, height: Int, hiDPI: Bool) {
            self.width = width
            self.height = height
            self.hiDPI = hiDPI
        }
    }

    public let size: Size
    public let refresh: Int

    public init(size: Size, refresh: Int) {
        self.size = size
        self.refresh = refresh
    }
}

/// 화면 하나의 위치와 모드.
public struct Placement: Equatable, Codable, Sendable {
    public var x: Int
    public var y: Int
    public var mode: ScreenMode?
}

/// 화면의 종류. 밝기를 조절하는 방법이 종류마다 다르다.
public enum ScreenKind: Sendable {
    /// Mac에 달린 화면.
    case builtIn
    /// macOS가 가상 장치로 다루는 화면. 사이드카로 연결한 iPad와 AirPlay 화면이 여기에 든다.
    case virtualDevice
    /// 케이블로 연결한 모니터.
    case external
}

/// macOS의 화면 구성을 읽고 바꾼다.
public enum DisplaySystem {
    private typealias Rotate = @convention(c) (CGDirectDisplayID, Int) -> Int32
    private typealias Query = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias SetHDR = @convention(c) (CGDirectDisplayID, Bool, Int32, Int32) -> Int32
    private typealias Enable = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
    private typealias Info = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    private static let rotate: Rotate? = PrivateSymbol.find("SLSSetDisplayRotation")
    private static let hdrSupported: Query? = PrivateSymbol.find("SLSDisplaySupportsHDRMode")
    private static let hdrEnabled: Query? = PrivateSymbol.find("SLSDisplayIsHDRModeEnabled")
    private static let setHDR: SetHDR? = PrivateSymbol.find("SLSDisplaySetHDRModeEnabled")
    private static let enable: Enable? = PrivateSymbol.find("SLSConfigureDisplayEnabled")
    private static let info: Info? = PrivateSymbol.find("CoreDisplay_DisplayCreateInfoDictionary")

    // MARK: 종류

    public static func kind(of display: CGDirectDisplayID) -> ScreenKind {
        if CGDisplayIsBuiltin(display) != 0 { return .builtIn }
        let values = info?(display)?.takeRetainedValue() as? [String: Any]
        let isVirtual = ["kCGDisplayIsVirtualDevice", "kCGDisplayIsAirPlay"].contains { values?[$0] as? Bool == true }
        return isVirtual ? .virtualDevice : .external
    }

    // MARK: 모드

    public static func modes(of display: CGDirectDisplayID) -> [ScreenMode] {
        Array(Set(systemModes(of: display).map(ScreenMode.init))).sorted {
            ($0.size.hiDPI ? 1 : 0, $0.size.width, $0.size.height, $0.refresh)
                > ($1.size.hiDPI ? 1 : 0, $1.size.width, $1.size.height, $1.refresh)
        }
    }

    public static func mode(of display: CGDirectDisplayID) -> ScreenMode? {
        CGDisplayCopyDisplayMode(display).map(ScreenMode.init)
    }

    /// 지금 쓰는 화면 모드의 픽셀 수.
    public static func pixelSize(of display: CGDirectDisplayID) -> CGSize? {
        CGDisplayCopyDisplayMode(display).map { CGSize(width: $0.pixelWidth, height: $0.pixelHeight) }
    }

    public static func setMode(_ mode: ScreenMode, of display: CGDirectDisplayID, permanently: Bool) throws {
        try configure(permanently ? .permanently : .forSession) { try setMode(mode, of: display, in: $0) }
    }

    /// 해상도를 바꿀 때 지금 주사율을 유지하고, 지원하지 않으면 가장 높은 주사율을 고른다.
    public static func preferred(_ size: ScreenMode.Size, refresh: Int?, in modes: [ScreenMode]) -> ScreenMode? {
        let candidates = modes.filter { $0.size == size }
        return candidates.first { $0.refresh == refresh } ?? candidates.max { $0.refresh < $1.refresh }
    }

    private static func setMode(
        _ mode: ScreenMode, of display: CGDirectDisplayID, in config: CGDisplayConfigRef
    ) throws {
        guard let match = systemModes(of: display).first(where: { ScreenMode($0) == mode }) else {
            throw DisplayError(errorDescription: "이 모니터에서 쓸 수 없는 화면 모드입니다.")
        }
        try check(CGConfigureDisplayWithDisplayMode(config, display, match, nil))
    }

    private static func systemModes(of display: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        let all = CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode] ?? []
        return all.filter { $0.isUsableForDesktopGUI() }
    }

    // MARK: 회전과 HDR

    public static func rotation(of display: CGDirectDisplayID) -> Int { Int(CGDisplayRotation(display).rounded()) }

    public static func setRotation(_ degrees: Int, of display: CGDirectDisplayID) throws {
        guard [0, 90, 180, 270].contains(degrees), let rotate, rotate(display, degrees) == 0 else {
            throw DisplayError(errorDescription: "화면을 회전하지 못했습니다.")
        }
    }

    public static func supportsHDR(_ display: CGDirectDisplayID) -> Bool { hdrSupported?(display) ?? false }
    public static func isHDROn(_ display: CGDirectDisplayID) -> Bool { hdrEnabled?(display) ?? false }

    public static func setHDR(_ on: Bool, of display: CGDirectDisplayID) throws {
        guard let setHDR, setHDR(display, on, 0, 0) == 0 else {
            throw DisplayError(errorDescription: "HDR 설정을 바꾸지 못했습니다.")
        }
    }

    // MARK: 배치

    public static func onlineDisplays() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    public static func placement(of display: CGDirectDisplayID) -> Placement {
        let origin = CGDisplayBounds(display).origin
        return Placement(x: Int(origin.x), y: Int(origin.y), mode: mode(of: display))
    }

    public static func apply(_ placements: [CGDirectDisplayID: Placement]) throws {
        try configure(.permanently) { config in
            for (display, target) in placements {
                if let mode = target.mode, mode != self.mode(of: display) {
                    try setMode(mode, of: display, in: config)
                }
                try check(CGConfigureDisplayOrigin(config, display, Int32(target.x), Int32(target.y)))
            }
        }
    }

    /// macOS에서는 원점에 놓인 화면이 주 모니터다. 서로의 위치 관계는 유지한 채 전체를 옮긴다.
    static func moved(_ placements: [CGDirectDisplayID: Placement], main: CGDirectDisplayID)
        -> [CGDirectDisplayID: Placement] {
        guard let origin = placements[main] else { return placements }
        return placements.mapValues { Placement(x: $0.x - origin.x, y: $0.y - origin.y, mode: $0.mode) }
    }

    public static func setMain(_ display: CGDirectDisplayID) throws {
        let current = Dictionary(uniqueKeysWithValues: onlineDisplays().map { ($0, placement(of: $0)) })
        try apply(moved(current, main: display))
    }

    public static func mirrorSource(of display: CGDirectDisplayID) -> CGDirectDisplayID? {
        let source = CGDisplayMirrorsDisplay(display)
        return source == kCGNullDirectDisplay ? nil : source
    }

    public static func setMirror(_ display: CGDirectDisplayID, of source: CGDirectDisplayID?) throws {
        try configure(.permanently) {
            try check(CGConfigureDisplayMirrorOfDisplay($0, display, source ?? kCGNullDirectDisplay))
        }
    }

    // MARK: 연결

    /// 연결을 해제한 프로세스가 죽어도 macOS는 화면을 되돌려 주지 않는다. 부르는 쪽에서 기록해 두고 되돌려야 한다.
    public static func setConnected(_ connected: Bool, _ display: CGDirectDisplayID) throws {
        if !connected, onlineDisplays().filter({ $0 != display }).isEmpty {
            throw DisplayError(errorDescription: "마지막 남은 화면은 연결을 해제할 수 없습니다.")
        }
        guard let enable else {
            throw DisplayError(errorDescription: "이 macOS에서는 연결 해제를 지원하지 않습니다.")
        }
        try configure(.forSession) { try check(enable($0, display, connected)) }
    }

    // MARK: 공통

    private static func configure(_ option: CGConfigureOption, _ body: (CGDisplayConfigRef) throws -> Void) throws {
        var config: CGDisplayConfigRef?
        try check(CGBeginDisplayConfiguration(&config))
        guard let config else { return }
        do { try body(config) } catch {
            CGCancelDisplayConfiguration(config)
            throw error
        }
        try check(CGCompleteDisplayConfiguration(config, option))
    }

    private static func check(_ error: CGError) throws {
        guard error == .success else {
            throw DisplayError(errorDescription: "macOS가 화면 설정을 거부했습니다. (코드 \(error.rawValue))")
        }
    }
}

extension ScreenMode {
    init(_ mode: CGDisplayMode) {
        self.init(
            size: Size(width: mode.width, height: mode.height, hiDPI: mode.pixelWidth > mode.width),
            refresh: Int(mode.refreshRate.rounded()))
    }
}

/// 공개 헤더가 없는 시스템 함수를 실행 중에 찾는다. macOS 업데이트로 사라져도 앱이 켜지기는 한다.
enum PrivateSymbol {
    private static let libraries: [UnsafeMutableRawPointer] = [
        "/System/Library/Frameworks/IOKit.framework/IOKit",
        "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay",
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
    ].compactMap { (path: String) in dlopen(path, RTLD_NOW) }

    static func find<T>(_ name: String) -> T? {
        libraries.lazy.compactMap { (library: UnsafeMutableRawPointer) in dlsym(library, name) }.first.map { unsafeBitCast($0, to: T.self) }
    }
}
