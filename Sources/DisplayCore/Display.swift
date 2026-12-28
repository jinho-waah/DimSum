import CoreGraphics
import Foundation

public struct Display: Identifiable, Equatable, Codable, Sendable {
    /// macOS가 모니터마다 붙이는 UUID. 다시 연결해도 유지된다.
    public let id: String
    public let displayID: CGDirectDisplayID
    /// macOS가 부르는 모니터 이름. 같은 모델이 여러 대면 "U27G4 (1)"처럼 번호가 붙는다.
    public let name: String
    /// 이 앱이 만든 가상 화면인지.
    public let isVirtual: Bool

    public init(id: String, displayID: CGDirectDisplayID, name: String, isVirtual: Bool = false) {
        self.id = id
        self.displayID = displayID
        self.name = name
        self.isVirtual = isVirtual
    }
}

public protocol BrightnessControlling: Sendable {
    func displays() async throws -> [Display]
    func brightness(of display: Display) async throws -> Double
    func setBrightness(_ value: Double, of display: Display) async throws
    /// 키보드의 밝기 키를 누르면 macOS가 직접 밝기를 바꾸는 화면인지.
    func followsSystemKeys(_ display: Display) async -> Bool
    /// macOS가 직접 바꾸는 화면의 밝기가 바뀔 때마다 `changed`를 부른다. 다시 부르면 새로 등록한다.
    func watchSystemBrightness(of display: Display, changed: @escaping @Sendable () -> Void) async
    /// macOS가 직접 바꾸는 화면의 지금 밝기.
    func systemBrightness(of display: Display) async throws -> Double
}

extension BrightnessControlling {
    public func followsSystemKeys(_ display: Display) async -> Bool { false }
    public func watchSystemBrightness(of display: Display, changed: @escaping @Sendable () -> Void) async {}
    public func systemBrightness(of display: Display) async throws -> Double { try await brightness(of: display) }
}

public enum Brightness {
    /// 0%까지 내리면 세 화면이 모두 꺼진 것처럼 보일 수 있어 하한을 둔다.
    public static let range: ClosedRange<Double> = 0.1...1.0
    public static let step = 0.05

    public static func clamp(_ value: Double) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// 현재 값에서 한 단계 이동하고 5% 눈금에 맞춘다.
    public static func stepped(from value: Double, up: Bool) -> Double {
        let position = value / step
        // 0.60 / 0.05 같은 부동소수 오차 때문에 한 단계를 건너뛰거나 멈추지 않도록 여유를 둔다.
        let next = up ? (position + 0.01).rounded(.down) + 1 : (position - 0.01).rounded(.up) - 1
        return clamp(next * step)
    }

    /// 50~100%는 모니터 백라이트로, 그 아래는 백라이트를 0으로 두고 화면 신호를 어둡게 해서 만든다.
    static func split(_ value: Double) -> (hardware: Double, software: Double) {
        value >= 0.5 ? ((value - 0.5) * 2, 1) : (0, value * 2)
    }

    static func join(hardware: Double, software: Double) -> Double {
        hardware > 0 ? 0.5 + hardware / 2 : software / 2
    }
}

public enum DisplayLayout {
    /// 책상에 놓인 순서대로 왼쪽부터 정렬한다.
    public static func leftToRight(_ displays: [Display], bounds: (CGDirectDisplayID) -> CGRect) -> [Display] {
        displays.map { ($0, bounds($0.displayID).minX) }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}
