import CoreGraphics
import Foundation
import Observation

/// 연속으로 들어오는 변경 중 항목별 마지막 값만 처리한다.
@MainActor
final class LatestWriter {
    private var pending: [String: () async -> Void] = [:]
    private var running: Set<String> = []

    func submit(_ key: String, _ work: @escaping () async -> Void) {
        pending[key] = work
        guard running.insert(key).inserted else { return }
        Task {
            while let next = pending.removeValue(forKey: key) { await next() }
            running.remove(key)
        }
    }
}

/// 모니터 한 대의 세부 설정. 항목마다 따로 관찰되므로 슬라이더 하나를 움직여도 그 값을 쓰는 줄만 다시 그린다.
@MainActor
@Observable
public final class DisplayDetail {
    public let display: Display
    public let kind: ScreenKind

    public private(set) var modes: [ScreenMode] = []
    public private(set) var mode: ScreenMode?
    public private(set) var rotation = 0
    public private(set) var isMain = false
    public private(set) var mirrorSource: CGDirectDisplayID?
    /// 모니터의 원래 사양표에 적힌 최대 주사율.
    public private(set) var maximumRefresh: Int?
    public private(set) var pipes: DisplayPipes?
    public private(set) var profile: URL?
    public private(set) var supportsHDR = false
    public private(set) var isHDROn = false
    /// 모니터가 지원하는 항목만 0...1 값으로 담는다.
    public private(set) var levels: [HardwareControl: Double] = [:]
    public private(set) var isMuted: Bool?
    public private(set) var inputs: [UInt8] = []
    public private(set) var input: UInt8?
    public private(set) var image = ImageAdjustments()
    public internal(set) var errorMessage: String?

    /// 모니터 하드웨어 값을 한 번이라도 읽었는지.
    public private(set) var isLoaded = false

    @ObservationIgnored private let controller: DisplayController
    @ObservationIgnored private let writer = LatestWriter()
    @ObservationIgnored private var maximums: [HardwareControl: UInt16] = [:]
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var loadedAt = Date.distantPast
    /// 읽는 동안 사용자가 바꾼 항목. 뒤늦게 도착한 옛 값으로 덮어쓰지 않는다.
    @ObservationIgnored private var touched: Set<HardwareControl> = []

    init(_ display: Display, controller: DisplayController) {
        self.display = display
        self.controller = controller
        kind = DisplaySystem.kind(of: display.displayID)
    }

    /// macOS가 관리하는 값만 다시 읽는다.
    public func reloadSystem() {
        let id = display.displayID
        update(\.modes, DisplaySystem.modes(of: id))
        update(\.mode, DisplaySystem.mode(of: id))
        update(\.rotation, DisplaySystem.rotation(of: id))
        update(\.isMain, CGMainDisplayID() == id)
        update(\.mirrorSource, DisplaySystem.mirrorSource(of: id))
        update(\.profile, ColorProfiles.custom(for: id))
        update(\.supportsHDR, DisplaySystem.supportsHDR(id))
        update(\.isHDROn, DisplaySystem.isHDROn(id))
    }

    /// 모니터 버튼으로도 값이 바뀔 수 있어, 읽은 지 1분이 지났으면 다시 읽는다.
    public func loadIfStale() async {
        if loadedAt.timeIntervalSinceNow < -60 { await load() } else { reloadSystem() }
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        touched = []
        defer {
            isLoading = false
            update(\.isLoaded, true)
        }
        reloadSystem()
        do {
            update(\.image, try await controller.image(of: display))
            // 가상 화면에는 모니터 하드웨어가 없다.
            guard !display.isVirtual else { return }
            await loadConnection()
            let values = try await read([.contrast, .volume, .red, .green, .blue, .mute, .input])
            let inputs = values[.input] == nil ? [] : try await controller.inputs(of: display)
            // 읽는 데 몇 초가 걸리므로, 줄이 하나씩 나타나지 않게 다 읽은 뒤 한꺼번에 보여준다.
            apply(values)
            update(\.inputs, inputs)
            loadedAt = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadConnection() async {
        let info = await Task.detached { [display] in RefreshLimiter.info(of: display) }.value
        update(\.maximumRefresh, info.maximumRefresh)
        update(\.pipes, info.pipes)
    }

    func loadVolumeIfNeeded() async {
        guard levels[.volume] == nil else { return }
        do { apply(try await read([.volume, .mute])) } catch { errorMessage = error.localizedDescription }
    }

    private func read(_ controls: [HardwareControl]) async throws -> [HardwareControl: HardwareValue] {
        var values: [HardwareControl: HardwareValue] = [:]
        for control in controls { values[control] = try await controller.read(control, of: display) }
        return values
    }

    private func apply(_ values: [HardwareControl: HardwareValue]) {
        var next = levels
        for (control, value) in values where !touched.contains(control) {
            // 음소거와 입력은 크기가 아니라 번호라서 하위 바이트만 뜻이 있다.
            switch control {
            case .mute: update(\.isMuted, value.current & 0xFF == 1)
            case .input: update(\.input, UInt8(value.current & 0xFF))
            default:
                maximums[control] = value.maximum
                next[control] = Double(value.current) / Double(value.maximum)
            }
        }
        update(\.levels, next)
    }

    /// 값이 그대로면 화면을 다시 그리지 않는다.
    private func update<T: Equatable>(_ path: ReferenceWritableKeyPath<DisplayDetail, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    public func setLevel(_ value: Double, for control: HardwareControl) {
        guard let maximum = maximums[control] else { return }
        levels[control] = value
        write(UInt16((value * Double(maximum)).rounded()), to: control)
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
        write(muted ? 1 : 2, to: .mute)
    }

    public func setInput(_ code: UInt8) {
        input = code
        write(UInt16(code), to: .input)
    }

    public func setImage(_ image: ImageAdjustments) {
        self.image = image
        submit("image") { [controller, display] in try await controller.setImage(image, of: display) }
    }

    /// 화면 구성을 바꾸고 결과를 다시 읽는다. 실패하면 이유를 남긴다.
    @discardableResult
    func change(_ body: () throws -> Void) -> Bool {
        do {
            try body()
            errorMessage = nil
            reloadSystem()
            return true
        } catch {
            errorMessage = error.localizedDescription
            reloadSystem()
            return false
        }
    }

    private func write(_ value: UInt16, to control: HardwareControl) {
        touched.insert(control)
        submit("\(control)") { [controller, display] in try await controller.write(value, to: control, of: display) }
    }

    private func submit(_ key: String, _ work: @escaping () async throws -> Void) {
        writer.submit(key) { [weak self] in
            do {
                try await work()
                self?.update(\.errorMessage, nil)
            } catch {
                self?.errorMessage = error.localizedDescription
            }
        }
    }
}
