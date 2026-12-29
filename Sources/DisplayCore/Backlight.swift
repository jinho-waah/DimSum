import CoreGraphics
import Foundation
import os

/// Mac에 달린 화면의 실제 밝기. 키보드의 밝기 키와 제어 센터가 바꾸는 바로 그 값이다.
/// 공개 헤더가 없는 시스템 함수를 쓴다.
struct Backlight {
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Watch = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    private typealias Unwatch = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32
    private typealias Changed = @convention(c) (CGDirectDisplayID, Double) -> Void

    private static let can: Can? = PrivateSymbol.find("DisplayServicesCanChangeBrightness")
    private static let get: Get? = PrivateSymbol.find("DisplayServicesGetBrightness")
    private static let set: Set? = PrivateSymbol.find("DisplayServicesSetBrightness")
    private static let changed: Changed? = PrivateSymbol.find("DisplayServicesBrightnessChanged")

    private static let watch: Watch? = PrivateSymbol.find("DisplayServicesRegisterForBrightnessChangeNotifications")
    private static let unwatch: Unwatch? = PrivateSymbol.find("DisplayServicesUnregisterForBrightnessChangeNotifications")
    /// 지켜보는 화면과 밝기가 바뀌면 부를 함수. 함수를 잠금 안에 그대로 넣으면 잠금을 쓸 때마다 한 겹씩
    /// 더 감싸여, 며칠 뒤 다시 등록할 때 한꺼번에 풀리며 스택이 넘친다. 클래스에 담으면 참조만 오간다.
    private final class Watcher: Sendable {
        let id: CGDirectDisplayID
        let changed: @Sendable () -> Void

        init(id: CGDirectDisplayID, changed: @escaping @Sendable () -> Void) { (self.id, self.changed) = (id, changed) }
    }

    /// 지금 지켜보는 화면. 내장 화면은 하나뿐이다.
    private static let watched = OSAllocatedUnfairLock<Watcher?>(initialState: nil)

    /// 등록한 것을 풀 때 알아보는 표시.
    private static let observer = UnsafeRawPointer(bitPattern: 1)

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

    /// 누가 바꾸었든 밝기가 바뀌면 부른다. 자동 밝기, 제어 센터, 밝기 키, 이 앱이 바꾼 것이 모두 온다.
    /// 부르는 스레드는 정해져 있지 않다. 전에 지켜보던 것은 그만둔다.
    func onChange(_ changed: @escaping @Sendable () -> Void) {
        guard let watch = Self.watch, let unwatch = Self.unwatch else { return }
        if let old = Self.remember(displayID, changed) { _ = unwatch(old, Self.observer) }
        _ = watch(displayID, Self.observer) { _, _, _, _, _ in Backlight.signal() }
    }

    /// 지켜볼 화면을 바꾸고, 전에 지켜보던 화면을 돌려준다.
    static func remember(_ id: CGDirectDisplayID, _ changed: @escaping @Sendable () -> Void) -> CGDirectDisplayID? {
        let new = Watcher(id: id, changed: changed)
        return watched.withLock { watched in
            defer { watched = new }
            return watched?.id
        }
    }

    /// macOS가 밝기가 바뀌었다고 알려 올 때마다 불린다.
    static func signal() { watched.withLock { $0 }?.changed() }

    func set(_ value: Double) -> Bool {
        guard let set = Self.set, set(displayID, Float(min(max(value, 0), 1))) == 0 else { return false }
        // 시스템 설정과 제어 센터의 슬라이더도 새 값을 보여주게 한다.
        Self.changed?(displayID, value)
        return true
    }
}
