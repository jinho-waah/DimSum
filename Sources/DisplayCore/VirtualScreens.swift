import CoreGraphics
import Foundation
import VirtualDisplay

public struct VirtualScreenConfig: Identifiable, Equatable, Codable, Sendable {
    public let id: UInt32
    public var name: String
    public var width: Int
    public var height: Int
    public var hiDPI: Bool
    public var isOn: Bool
}

/// 앱이 켜져 있는 동안만 존재하는 가상 화면들.
@MainActor
public final class VirtualScreens {
    nonisolated static let vendor: UInt32 = 0x4443

    private var active: [UInt32: VirtualDisplay] = [:]

    public init() {}

    public func displayID(of config: VirtualScreenConfig) -> CGDirectDisplayID? { active[config.id]?.displayID }

    /// `placing`은 새 화면의 번호와 만들기 전의 배치를 받아 새 배치를 정한다. 없으면 새 화면을 맨 오른쪽에 둔다.
    public func turnOn(
        _ config: VirtualScreenConfig,
        placing: ((CGDirectDisplayID, [CGDirectDisplayID: Placement]) -> [CGDirectDisplayID: Placement])? = nil
    ) async throws {
        guard active[config.id] == nil else { return }
        let before = Dictionary(
            uniqueKeysWithValues: DisplaySystem.onlineDisplays().map { ($0, DisplaySystem.placement(of: $0)) })
        let edge = before.keys.map { CGDisplayBounds($0).maxX }.max() ?? 0
        guard let display = VirtualDisplay(
            name: config.name, width: UInt32(config.width), height: UInt32(config.height),
            hiDPI: config.hiDPI, vendor: Self.vendor, serial: config.id)
        else { throw DisplayError(errorDescription: "가상 화면을 만들지 못했습니다.") }
        active[config.id] = display

        for _ in 0..<30 where !DisplaySystem.onlineDisplays().contains(display.displayID) {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(500))
        // macOS는 새 화면을 기존 모니터 사이에 끼워 넣기도 한다. 원래 배치를 지키고 새 화면은 맨 오른쪽에 둔다.
        var placements = before
        placements[display.displayID] = Placement(x: Int(edge), y: 0, mode: nil)
        try DisplaySystem.apply(placing?(display.displayID, before) ?? placements)
    }

    public func turnOff(_ id: UInt32) {
        autoreleasepool { _ = active.removeValue(forKey: id) }
    }
}
