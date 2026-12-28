import AppKit

public struct DisplayError: LocalizedError {
    public let errorDescription: String?

    public init(errorDescription: String?) { self.errorDescription = errorDescription }
}

/// 다른 앱의 도움 없이 모니터를 직접 제어한다.
public actor DisplayController: BrightnessControlling {
    private var devices: [String: DisplayDevice] = [:]

    public init() {}

    public func displays() async throws -> [Display] {
        let found = await MainActor.run {
            NSScreen.screens.compactMap { screen -> Display? in
                let key = NSDeviceDescriptionKey("NSScreenNumber")
                guard let displayID = screen.deviceDescription[key] as? CGDirectDisplayID,
                      let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
                else { return nil }
                return Display(
                    id: CFUUIDCreateString(nil, uuid) as String, displayID: displayID, name: screen.localizedName,
                    isVirtual: CGDisplayVendorNumber(displayID) == VirtualScreens.vendor)
            }
        }
        for display in found where devices[display.id]?.displayID != display.displayID {
            devices[display.id] = DisplayDevice(display)
        }
        return found
    }

    public func brightness(of display: Display) async throws -> Double {
        try await device(display).brightness()
    }

    public func setBrightness(_ value: Double, of display: Display) async throws {
        try await device(display).setBrightness(value)
    }

    public func followsSystemKeys(_ display: Display) async -> Bool { devices[display.id]?.backlight != nil }

    public func watchSystemBrightness(of display: Display, changed: @escaping @Sendable () -> Void) async {
        devices[display.id]?.backlight?.onChange(changed)
    }

    public func systemBrightness(of display: Display) async throws -> Double {
        try await device(display).systemBrightness()
    }

    public func read(_ control: HardwareControl, of display: Display) async throws -> HardwareValue? {
        try await device(display).read(control)
    }

    public func write(_ value: UInt16, to control: HardwareControl, of display: Display) async throws {
        try await device(display).write(value, to: control)
    }

    public func inputs(of display: Display) async throws -> [UInt8] {
        try await device(display).inputs()
    }

    public func image(of display: Display) async throws -> ImageAdjustments {
        try await device(display).imageAdjustments()
    }

    public func setImage(_ image: ImageAdjustments, of display: Display) async throws {
        try await device(display).setImage(image)
    }

    private func device(_ display: Display) throws -> DisplayDevice {
        guard let device = devices[display.id] else {
            throw DisplayError(errorDescription: "\(display.name) 모니터를 찾을 수 없습니다.")
        }
        return device
    }
}

/// 모니터 한 대. 읽기와 쓰기가 서로 끼어들지 않도록 모든 작업을 전용 큐에서 차례로 처리한다.
/// 모니터마다 큐가 따로라서 여러 대는 동시에 바뀐다.
private final class DisplayDevice: @unchecked Sendable {
    let displayID: CGDirectDisplayID
    private let name: String
    private let queue: DispatchQueue
    private let softwareKey: String
    private let imageKey: String
    private let inputsKey: String
    /// 내장 화면이면 macOS의 실제 밝기를 쓴다.
    let backlight: Backlight?
    /// 감마 테이블이 먹지 않는 화면이라 검은 막으로 덮어 어둡게 하는지.
    private let usesShade: Bool
    private var level = 1.0
    private var port: MonitorPort?
    private var dimmer: ScreenDimmer
    /// DDC를 지원하지 않으면 nil이고, 이때는 화면 신호만으로 밝기를 조절한다.
    private var hardware: HardwareValue?
    private var image = ImageAdjustments()

    init(_ display: Display) {
        displayID = display.displayID
        name = display.name
        queue = DispatchQueue(label: "display.\(display.id)", qos: .userInitiated)
        softwareKey = "software.\(display.id)"
        imageKey = "image.\(display.id)"
        inputsKey = "inputs.\(display.id)"
        if let data = UserDefaults.standard.data(forKey: imageKey),
           let saved = try? JSONDecoder().decode(ImageAdjustments.self, from: data) { image = saved }
        dimmer = ScreenDimmer(displayID: display.displayID)
        let kind = DisplaySystem.kind(of: display.displayID)
        backlight = kind == .builtIn ? Backlight(displayID: display.displayID) : nil
        usesShade = kind == .virtualDevice
    }

    func brightness() async throws -> Double {
        try await perform { [self] in
            if let backlight {
                // 예전에 화면 신호로 어둡게 해 둔 것이 남아 있으면 푼다. 색 조정은 그대로 입힌다.
                try dim(to: 1)
                level = backlight.value ?? level
                return level
            }
            hardware = withPort { $0.read(HardwareControl.brightness.rawValue) }
            let saved = UserDefaults.standard.object(forKey: softwareKey) as? Double ?? 1
            guard let hardware else {
                try dim(to: saved)
                return saved
            }
            // 백라이트가 0보다 크면 화면 신호는 원래대로여야 한다. 0이면 앱을 다시 켜거나
            // 잠자기에서 깬 뒤에도 마지막 어둡기를 이어서 적용한다.
            let software = hardware.current > 0 ? 1 : saved
            try dim(to: software)
            return Brightness.join(
                hardware: Double(hardware.current) / Double(hardware.maximum), software: software)
        }
    }

    /// 자주 불리므로 `brightness()`와 달리 화면 신호는 건드리지 않고 읽기만 한다.
    func systemBrightness() async throws -> Double {
        try await perform { [self] in
            guard let value = backlight?.value else {
                throw DisplayError(errorDescription: "\(name) 화면의 밝기를 읽지 못했습니다.")
            }
            level = value
            return value
        }
    }

    func setBrightness(_ value: Double) async throws {
        try await perform { [self] in
            if let backlight {
                guard backlight.set(value) else {
                    throw DisplayError(errorDescription: "\(name) 화면의 밝기를 바꾸지 못했습니다.")
                }
                level = value
                return
            }
            guard let maximum = hardware?.maximum else {
                try dim(to: value)
                return
            }
            let target = Brightness.split(value)
            let raw = UInt16((target.hardware * Double(maximum)).rounded())
            // 화면 신호만 바뀌는 구간에서는 같은 백라이트 값을 반복해서 보내지 않는다.
            if raw > 0 || hardware?.current != 0 {
                try send(raw, to: .brightness)
                hardware = HardwareValue(current: raw, maximum: maximum)
            }
            try dim(to: target.software)
        }
    }

    func read(_ control: HardwareControl) async throws -> HardwareValue? {
        try await perform { [self] in withPort { $0.read(control.rawValue) } }
    }

    func write(_ value: UInt16, to control: HardwareControl) async throws {
        try await perform { [self] in try send(value, to: control) }
    }

    /// 읽는 데 몇 초가 걸리고 바뀌지 않는 정보라서 한 번 읽으면 저장해 둔다.
    func inputs() async throws -> [UInt8] {
        try await perform { [self] in
            if let saved = UserDefaults.standard.array(forKey: inputsKey) as? [Int] { return saved.map(UInt8.init) }
            guard let text = withPort({ $0.capabilities() }) else { return [] }
            let inputs = MonitorInput.parse(capabilities: text)
            UserDefaults.standard.set(inputs.map(Int.init), forKey: inputsKey)
            return inputs
        }
    }

    func imageAdjustments() async throws -> ImageAdjustments {
        try await perform { [self] in image }
    }

    func setImage(_ image: ImageAdjustments) async throws {
        try await perform { [self] in
            self.image = image
            UserDefaults.standard.set(try JSONEncoder().encode(image), forKey: imageKey)
            try dim(to: UserDefaults.standard.object(forKey: softwareKey) as? Double ?? 1)
        }
    }

    private func send(_ value: UInt16, to control: HardwareControl) throws {
        guard withPort({ $0.write(control.rawValue, value) ? true : nil }) == true else {
            throw DisplayError(errorDescription: "\(name) 모니터가 응답하지 않습니다.")
        }
    }

    private func dim(to factor: Double) throws {
        if usesShade {
            let id = displayID
            Task { @MainActor in ScreenShade.shared.set(dim: factor, on: id) }
        } else if !dimmer.apply(dim: factor, image: image) {
            throw DisplayError(errorDescription: "\(name) 화면 신호를 조정하지 못했습니다.")
        }
        UserDefaults.standard.set(factor, forKey: softwareKey)
    }

    /// 잠자기나 재연결 뒤에는 통로가 끊길 수 있어, 실패하면 한 번 새로 연다.
    private func withPort<T>(_ body: (MonitorPort) -> T?) -> T? {
        if let port, let result = body(port) { return result }
        port = MonitorPort(displayID: displayID)
        return port.flatMap(body)
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }
}
