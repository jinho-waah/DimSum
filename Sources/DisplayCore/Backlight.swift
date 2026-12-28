import CoreGraphics
import Foundation

/// Mac에 달린 화면의 실제 밝기. 키보드의 밝기 키와 제어 센터가 바꾸는 바로 그 값이다.
/// 공개 헤더가 없는 시스템 함수를 쓴다.
struct Backlight {
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Changed = @convention(c) (CGDirectDisplayID, Double) -> Void

    private static let can: Can? = PrivateSymbol.find("DisplayServicesCanChangeBrightness")
    private static let get: Get? = PrivateSymbol.find("DisplayServicesGetBrightness")
    private static let set: Set? = PrivateSymbol.find("DisplayServicesSetBrightness")
    private static let changed: Changed? = PrivateSymbol.find("DisplayServicesBrightnessChanged")

    let displayID: CGDirectDisplayID

    /// macOS를 통해 밝기를 읽고 바꿀 수 있는 내장 화면이 아니면 nil.
    init?(displayID: CGDirectDisplayID) {
        guard CGDisplayIsBuiltin(displayID) != 0, Self.can?(displayID) == true, Self.set != nil else { return nil }
        self.displayID = displayID
        guard value != nil else { return nil }
    }

    /// 0...1. 읽지 못하면 nil.
    var value: Double? {
        var level: Float = 0
        guard let get = Self.get, get(displayID, &level) == 0, (0...1).contains(level) else { return nil }
        return Double(level)
    }

    func set(_ value: Double) -> Bool {
        guard let set = Self.set, set(displayID, Float(min(max(value, 0), 1))) == 0 else { return false }
        // 시스템 설정과 제어 센터의 슬라이더도 새 값을 보여주게 한다.
        Self.changed?(displayID, value)
        return true
    }
}
