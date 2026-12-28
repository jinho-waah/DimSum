import CoreGraphics
import Foundation

/// 밝기, 색상, 해상도, 배치를 묶어 저장한 상태.
public struct Preset: Identifiable, Equatable, Codable, Sendable {
    public struct State: Equatable, Codable, Sendable {
        var brightness: Double?
        var image: ImageAdjustments
        var placement: Placement
    }

    public let id: UUID
    public var name: String
    var states: [String: State]
}

@MainActor
public final class AppModel: ObservableObject {
    /// 새 설정을 시험하는 중. 시간 안에 확인하지 않으면 이전으로 돌아간다.
    public struct Trial: Equatable {
        public let title: String
        public var secondsLeft: Int
    }

    public let brightness: BrightnessModel
    @Published public private(set) var details: [String: DisplayDetail] = [:]
    @Published public private(set) var displays: [Display] = []
    @Published public private(set) var disconnected: [Display] = []
    @Published public private(set) var trial: Trial?
    @Published public private(set) var presets: [Preset]
    @Published public private(set) var virtualConfigs: [VirtualScreenConfig]
    /// 다른 방향이나 크기로 쓰도록 설정한 화면들.
    @Published private var relays: [String: RelayConfig]
    /// 지금 옮겨 보여주고 있는 화면들. 앱이 이것을 보고 그림을 보여줄 창을 띄운다.
    @Published public private(set) var relayLinks: [RelayLink] = []
    @Published public private(set) var protectsLayout: Bool
    @Published private var layouts: LayoutMemory
    /// 모니터별 주사율 상한. 0은 사용자가 제한하지 않기로 고른 것이고, 없으면 자동 설정을 따른다.
    @Published private var refreshLimits: [String: Int]
    /// 120Hz가 넘는 모니터를 연결하면 120Hz로 제한할지.
    @Published public private(set) var limitsAutomatically: Bool
    @Published public private(set) var isLimiting = false
    /// HiDPI 해상도를 더한 모델과 그 전의 파일 내용. 파일이 없었으면 빈 값이다.
    @Published private var originalResolutionFiles: [String: Data]
    @Published public private(set) var isChangingSizes = false
    @Published public var message: String?

    var trialSeconds = 15

    private let controller = DisplayController()
    private let screens = VirtualScreens()
    private var trialTask: Task<Void, Never>?
    private var trialActions: (keep: () -> Void, revert: (_ declined: Bool) -> Void)?
    /// 자동으로 물었지만 답이 없던 모니터. 앱을 다시 켤 때까지 묻지 않는다.
    private var unanswered: Set<String> = []
    private var limitAttempts: [String: AttemptLog] = [:]
    private var guardTask: Task<Void, Never>?
    private var recentRestores: [Date] = []
    private var isSyncingRelays = false
    private var relaysNeedSync = false
    /// 옮겨 보여주기를 그만두면서 앱이 화면을 옮겼는지.
    private var relayMovedScreen = false

    public init() {
        brightness = BrightnessModel(client: controller)
        presets = Self.load("presets") ?? []
        virtualConfigs = Self.load("virtualScreens") ?? []
        relays = Self.load("relays") ?? [:]
        refreshLimits = Self.load("refreshLimits") ?? [:]
        originalResolutionFiles = Self.load("originalResolutionFiles") ?? [:]
        limitsAutomatically = UserDefaults.standard.object(forKey: "limitsAutomatically") as? Bool ?? true
        protectsLayout = UserDefaults.standard.bool(forKey: "protectsLayout")
        layouts = Self.load("layouts") ?? LayoutMemory(carryingOver: Self.load("layout"))
    }

    public func start() async {
        // 지난번에 비정상 종료됐다면 연결 해제한 모니터가 그대로 남아 있으므로 먼저 되살린다.
        restoreConnections()
        // 사양표를 시험하던 중에 앱이 죽었다면 확인되지 않은 변경이므로 되돌린다.
        if let output = UserDefaults.standard.string(forKey: Self.limitTrialKey) {
            RefreshLimiter.reset(output: output)
            UserDefaults.standard.removeObject(forKey: Self.limitTrialKey)
        }
        for config in virtualConfigs where config.isOn { await turnOn(config) }
        await refresh()
        await prepareConnectedDisplays()
        checkLayout()
    }

    public func refresh() async {
        await readDisplays()
        await syncRelays()
    }

    private func readDisplays() async {
        await brightness.refresh()
        let found = (try? await controller.displays()) ?? []
        if displays != found { displays = found }
        // 다른 모니터가 모두 뽑혀 볼 수 있는 화면이 없으면 해제해 둔 모니터를 되살린다.
        if displays.isEmpty { restoreConnections() }
        forgetDisconnected { gone in displays.contains { $0.id == gone.id } }
        let next = Dictionary(uniqueKeysWithValues: displays.map { display in
            let known = details[display.id].flatMap { $0.display == display ? $0 : nil }
            return (display.id, known ?? DisplayDetail(display, controller: controller))
        })
        for detail in next.values { detail.reloadSystem() }
        if details.mapValues(ObjectIdentifier.init) != next.mapValues(ObjectIdentifier.init) { details = next }
    }

    /// 세부 설정을 열었을 때 바로 보이도록 모니터 값을 미리 읽어 둔다.
    public func preloadDetails() async {
        let loads = details.values.filter { !$0.isLoaded }.map { detail in Task { await detail.load() } }
        for load in loads { await load.value }
    }

    public func label(for id: CGDirectDisplayID) -> String {
        displays.first { $0.displayID == id }?.name ?? "화면 \(id)"
    }

    // MARK: 화면 모드

    public func tryMode(_ mode: ScreenMode, on detail: DisplayDetail) {
        finishTrial(keep: false, declined: false)
        let id = detail.display.displayID
        guard let previous = DisplaySystem.mode(of: id), previous != mode,
              detail.change({ try DisplaySystem.setMode(mode, of: id, permanently: false) })
        else { return }
        func settle(on mode: ScreenMode) {
            do { try DisplaySystem.setMode(mode, of: id, permanently: true) } catch { message = error.localizedDescription }
            details[detail.display.id]?.reloadSystem()
        }
        beginTrial("이 화면 모드를 유지할까요?", seconds: trialSeconds) { [weak self] in
            settle(on: mode)
            self?.layoutChangedByUser()
        } revert: { _ in settle(on: previous) }
    }

    private func beginTrial(
        _ title: String, seconds: Int, keep: @escaping () -> Void, revert: @escaping (_ declined: Bool) -> Void
    ) {
        trialActions = (keep, revert)
        trial = Trial(title: title, secondsLeft: seconds)
        trialTask = Task { [weak self] in
            while let left = self?.trial?.secondsLeft, left > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self?.trial?.secondsLeft = left - 1
            }
            self?.finishTrial(keep: false, declined: false)
        }
    }

    /// 사용자가 유지나 되돌리기를 눌렀을 때.
    public func endTrial(keep: Bool) { finishTrial(keep: keep, declined: !keep) }

    private func finishTrial(keep: Bool, declined: Bool) {
        trialTask?.cancel()
        guard trial != nil, let actions = trialActions else { return }
        trial = nil
        trialActions = nil
        if keep { actions.keep() } else { actions.revert(declined) }
    }

    // MARK: 주사율 상한

    private static let limitTrialKey = "refreshLimitTrial"

    /// 연결할 때 자동으로 거는 상한.
    static let automaticLimit = 120

    public func refreshLimit(for display: Display) -> Int? {
        refreshLimits[display.id].flatMap { $0 > 0 ? $0 : nil }
    }

    public func setLimitsAutomatically(_ on: Bool) async {
        limitsAutomatically = on
        UserDefaults.standard.set(on, forKey: "limitsAutomatically")
        limitAttempts = [:]
        unanswered = []
        if on { await prepareConnectedDisplays() }
    }

    public func setRefreshLimit(_ limit: Int?, on detail: DisplayDetail) async {
        await changeLimit(limit, on: detail, automatically: false)
    }

    private func changeLimit(_ limit: Int?, on detail: DisplayDetail, automatically: Bool) async {
        finishTrial(keep: false, declined: false)
        let display = detail.display
        let previousLimit = refreshLimit(for: display)
        guard !isLimiting, limit != previousLimit, let output = MonitorPort.output(of: display.displayID) else { return }
        // 중간에 앱이 죽어도 다음에 켤 때 되돌릴 수 있도록 먼저 기록한다.
        UserDefaults.standard.set(output, forKey: Self.limitTrialKey)
        let previousMode = DisplaySystem.mode(of: display.displayID)

        if await applyLimit(limit, to: display, output: output, mode: previousMode) {
            message = nil
            guard let limit else { return saveLimit(nil, for: display) }
            // 자동으로 뜨는 창이라 알아차릴 시간을 두 배로 준다.
            beginTrial(
                "\(label(for: display.displayID)) 모니터를 최대 \(limit)Hz로 유지할까요?", seconds: trialSeconds * 2
            ) { [weak self] in
                self?.saveLimit(limit, for: display)
            } revert: { [weak self] declined in
                // 되돌리면 모니터가 다시 연결되므로, 그것을 새 연결로 보고 또 묻지 않도록 먼저 기록한다.
                if automatically { self?.unanswered.insert(display.id) }
                Task {
                    await self?.restoreLimit(previousLimit, for: display, output: output, mode: previousMode)
                    // 거절했으면 앞으로도 이 모니터에는 묻지 않는다.
                    if automatically, declined { self?.saveLimit(nil, for: display) }
                    if automatically, !declined {
                        self?.message = "확인이 없어 주사율 상한을 되돌렸습니다. 세부 설정의 상한에서 다시 켤 수 있습니다."
                    }
                }
            }
        } else {
            let reason = message
            await restoreLimit(previousLimit, for: display, output: output, mode: previousMode)
            message = (reason ?? "주사율 상한이 적용되지 않았습니다.") + " 이전 상태로 되돌렸습니다."
        }
    }

    /// 120Hz가 넘는 모니터를 제한한다. 사양표 변경은 모니터를 다시 연결하거나 Mac을
    /// 재시동하면 풀리므로, 저장해 둔 상한도 여기서 다시 건다.
    public func prepareConnectedDisplays() async {
        guard trial == nil, !isLimiting else { return }
        for display in displays where !display.isVirtual {
            guard trial == nil, let detail = details[display.id] else { return }
            if let limit = refreshLimit(for: display) {
                if !Self.obeys(limit, display.displayID), mayAttempt(display) { await reapply(limit, to: display) }
            } else if limitsAutomatically, refreshLimits[display.id] == nil, !unanswered.contains(display.id) {
                if detail.maximumRefresh == nil { await detail.loadConnection() }
                if (detail.maximumRefresh ?? 0) > Self.automaticLimit + 1, mayAttempt(display) {
                    await changeLimit(Self.automaticLimit, on: detail, automatically: true)
                }
            }
        }
    }

    private func mayAttempt(_ display: Display) -> Bool {
        limitAttempts[display.id, default: AttemptLog()].begin()
    }

    private func reapply(_ limit: Int, to display: Display) async {
        guard let output = MonitorPort.output(of: display.displayID) else { return }
        let mode = DisplaySystem.mode(of: display.displayID)
        if !(await applyLimit(limit, to: display, output: output, mode: mode)) {
            RefreshLimiter.reset(output: output)
            message = "\(label(for: display.displayID)) 모니터에 주사율 상한을 다시 걸지 못했습니다."
        }
    }

    private func restoreLimit(_ limit: Int?, for display: Display, output: String, mode: ScreenMode?) async {
        if !(await applyLimit(limit, to: display, output: output, mode: mode)) { RefreshLimiter.reset(output: output) }
        UserDefaults.standard.removeObject(forKey: Self.limitTrialKey)
    }

    private func saveLimit(_ limit: Int?, for display: Display) {
        refreshLimits[display.id] = limit ?? 0
        Self.save(refreshLimits, "refreshLimits")
        UserDefaults.standard.removeObject(forKey: Self.limitTrialKey)
    }

    /// 사양표를 바꾸고, 모니터가 다시 나타나 상한이 실제로 지켜지는지까지 확인한다.
    /// 더 기다릴 것이 있으면 `isReady`로 넘긴다. 끝내 준비되지 않아도 쓰던 해상도로는 돌려놓는다.
    private func applyLimit(
        _ limit: Int?, to display: Display, output: String, mode: ScreenMode?,
        until isReady: (CGDirectDisplayID) -> Bool = { _ in true }
    ) async -> Bool {
        isLimiting = true
        defer { isLimiting = false }
        do {
            try await Task.detached { try RefreshLimiter.apply(limit, output: output, displayID: display.id) }.value
        } catch {
            message = error.localizedDescription
            return false
        }
        for attempt in 1...20 {
            try? await Task.sleep(for: .milliseconds(500))
            guard let found = try? await controller.displays().first(where: { $0.id == display.id }) else { continue }
            if let limit, !Self.obeys(limit, found.displayID) { continue }
            let ready = isReady(found.displayID)
            guard ready || attempt == 20 else { continue }
            // 다시 연결되면 macOS가 낮은 주사율을 고르기도 하므로 쓰던 해상도로 맞춘다.
            let refresh = mode.map { min($0.refresh, limit ?? $0.refresh) }
            if let mode, let target = DisplaySystem.preferred(
                mode.size, refresh: refresh, in: DisplaySystem.modes(of: found.displayID)) {
                try? DisplaySystem.setMode(target, of: found.displayID, permanently: true)
            }
            if limit != nil { limitAttempts[display.id]?.succeed() }
            await self.refresh()
            await details[display.id]?.loadConnection()
            return ready
        }
        message = nil
        await self.refresh()
        return false
    }

    private static func obeys(_ limit: Int, _ display: CGDirectDisplayID) -> Bool {
        let highest = DisplaySystem.modes(of: display).map(\.refresh).max() ?? 0
        return highest > 0 && highest <= limit + 1
    }

    public func setRotation(_ degrees: Int, on detail: DisplayDetail) {
        if detail.change({ try DisplaySystem.setRotation(degrees, of: detail.display.displayID) }) {
            layoutChangedByUser()
        }
    }

    public func setHDR(_ on: Bool, on detail: DisplayDetail) {
        detail.change { try DisplaySystem.setHDR(on, of: detail.display.displayID) }
    }

    public func makeMain(_ detail: DisplayDetail) {
        if detail.change({ try DisplaySystem.setMain(detail.display.displayID) }) { layoutChangedByUser() }
    }

    public func mirror(_ detail: DisplayDetail, from source: CGDirectDisplayID?) {
        detail.change { try DisplaySystem.setMirror(detail.display.displayID, of: source) }
    }

    public func disconnect(_ detail: DisplayDetail) {
        // 해제하자마자 앱이 죽어도 되살릴 수 있도록 먼저 기록한다.
        disconnected.append(detail.display)
        Self.save(disconnected, "disconnected")
        if !detail.change({ try DisplaySystem.setConnected(false, detail.display.displayID) }) {
            forgetDisconnected { $0.id == detail.display.id }
        }
    }

    public func reconnect(_ display: Display) {
        do {
            try DisplaySystem.setConnected(true, display.displayID)
            forgetDisconnected { $0.id == display.id }
        } catch { message = error.localizedDescription }
    }

    /// 앱을 켜고 끌 때 해제해 둔 모니터를 모두 다시 연결한다.
    public func restoreConnections() {
        let saved: [Display] = Self.load("disconnected") ?? []
        let online = DisplaySystem.onlineDisplays()
        // 그 사이 뽑힌 모니터는 되살릴 수 없는 것이 정상이라 실패해도 넘어간다.
        for display in saved where !online.contains(display.displayID) {
            try? DisplaySystem.setConnected(true, display.displayID)
        }
        forgetDisconnected { _ in true }
    }

    private func forgetDisconnected(_ matches: (Display) -> Bool) {
        disconnected.removeAll(where: matches)
        Self.save(disconnected, "disconnected")
    }

    // MARK: HiDPI 해상도 추가

    public func hasMoreSizes(_ display: Display) -> Bool { originalResolutionFiles[ResolutionFile(display).name] != nil }

    /// HiDPI 해상도를 촘촘하게 더하거나, 더하기 전으로 되돌린다. 같은 모델인 모니터에 모두 적용된다.
    public func setMoreSizes(_ on: Bool, on detail: DisplayDetail) async {
        guard !isChangingSizes, !isLimiting, trial == nil, on != hasMoreSizes(detail.display) else { return }
        isChangingSizes = true
        defer { isChangingSizes = false }
        let file = ResolutionFile(detail.display)
        var succeeded = false
        do {
            let command: String
            if on {
                command = try file.writeCommand(file.contents(adding: await sizesToAdd(for: detail.display)))
                // 중간에 앱이 죽어도 되돌릴 수 있도록 먼저 기록한다.
                saveOriginal(file.contents ?? Data(), of: file)
            } else {
                command = file.restoreCommand(originalResolutionFiles[file.name] ?? Data())
            }
            succeeded = try await Administrator.run(
                command, reason: on ? "DimSum이 이 모니터에 HiDPI 해상도를 추가합니다." : "DimSum이 추가한 HiDPI 해상도를 지웁니다.")
            message = nil
        } catch { message = error.localizedDescription }
        // 더하지 못했거나 다 지웠으면 기록도 남기지 않는다.
        if succeeded != on { saveOriginal(nil, of: file) }
        if succeeded { await reloadSizes(from: file) }
    }

    private func sizesToAdd(for display: Display) async throws -> [ScreenMode.Size] {
        let panel = await Task.detached { MonitorPort(displayID: display.displayID)?.edid()?.panel }.value
        guard let panel else { throw DisplayError(errorDescription: "모니터의 사양표를 읽을 수 없습니다.") }
        return ResolutionFile.sizes(for: panel)
    }

    /// macOS는 모니터가 연결될 때 파일을 읽으므로, 지금 쓰는 사양표를 한 번 더 적용해 다시 연결되게 한다.
    private func reloadSizes(from file: ResolutionFile) async {
        func sizes(_ id: CGDirectDisplayID) -> Set<ScreenMode.Size> { Set(DisplaySystem.modes(of: id).map(\.size)) }
        var unchanged: [String] = []
        for display in displays.filter({ ResolutionFile($0).name == file.name }) {
            let before = sizes(display.displayID)
            let mode = DisplaySystem.mode(of: display.displayID)
            guard let output = MonitorPort.output(of: display.displayID),
                  await applyLimit(
                      refreshLimit(for: display), to: display, output: output, mode: mode,
                      // 다시 연결되는 동안에는 목록이 비어 있을 수 있다.
                      until: { ![[], before].contains(sizes($0)) })
            else {
                unchanged.append(display.name)
                continue
            }
            // 쓰던 해상도까지 지워졌으면 배치 보호가 그리로 되돌리려 하지 않도록 지금 배치를 새로 기억한다.
            if details[display.id]?.mode?.size != mode?.size { layoutChangedByUser() }
        }
        guard !unchanged.isEmpty else { return }
        message = "\(unchanged.joined(separator: ", ")) 모니터의 해상도 목록이 아직 바뀌지 않았습니다. "
            + "모니터 케이블을 뽑았다 꽂거나 Mac을 재시동해 주세요."
    }

    private func saveOriginal(_ contents: Data?, of file: ResolutionFile) {
        originalResolutionFiles[file.name] = contents
        Self.save(originalResolutionFiles, "originalResolutionFiles")
    }

    // MARK: 음량

    /// 음량을 지원하는 모니터 전체를 한 단계 올리거나 내리고, 새 음량을 돌려준다.
    public func stepVolume(up: Bool) async -> Double? {
        let targets = await displaysWithVolume()
        guard let current = targets.compactMap({ $0.levels[.volume] }).max() else { return nil }
        let next = min(max(current + (up ? Brightness.step : -Brightness.step), 0), 1)
        for detail in targets {
            detail.setLevel(next, for: .volume)
            if detail.isMuted == true, up { detail.setMuted(false) }
        }
        return next
    }

    public func toggleMute() async -> Bool? {
        let targets = await displaysWithVolume().filter { $0.isMuted != nil }
        guard !targets.isEmpty else { return nil }
        let muted = !targets.allSatisfy { $0.isMuted == true }
        for detail in targets { detail.setMuted(muted) }
        return muted
    }

    private func displaysWithVolume() async -> [DisplayDetail] {
        for detail in details.values where !detail.display.isVirtual { await detail.loadVolumeIfNeeded() }
        return details.values.filter { $0.levels[.volume] != nil }
    }

    // MARK: 색상 프로필

    public func setProfile(_ url: URL?, on detail: DisplayDetail) {
        detail.change { try ColorProfiles.set(url, for: detail.display.displayID) }
        // 프로필이 바뀌면 macOS가 감마 테이블을 새로 쓰므로 어둡기와 색 조정을 다시 입힌다.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            await brightness.refresh()
        }
    }

    // MARK: 프리셋

    public func savePreset(named name: String) async {
        var states: [String: Preset.State] = [:]
        for display in displays {
            states[display.id] = Preset.State(
                brightness: brightness.items.first { $0.id == display.id }?.value,
                image: (try? await controller.image(of: display)) ?? ImageAdjustments(),
                placement: DisplaySystem.placement(of: display.displayID))
        }
        presets.append(Preset(id: UUID(), name: name, states: states))
        Self.save(presets, "presets")
    }

    public func applyPreset(_ preset: Preset) async {
        do {
            try place(preset.states.mapValues(\.placement))
            layoutChangedByUser()
            for display in displays {
                guard let state = preset.states[display.id] else { continue }
                try await controller.setImage(state.image, of: display)
                details[display.id]?.setImage(state.image)
                if let value = state.brightness { brightness.set(value, for: display.id) }
            }
            message = nil
        } catch { message = error.localizedDescription }
    }

    public func deletePreset(_ preset: Preset) {
        presets.removeAll { $0.id == preset.id }
        Self.save(presets, "presets")
    }

    // MARK: 배치 보호

    public func setProtectsLayout(_ on: Bool) {
        protectsLayout = on
        UserDefaults.standard.set(on, forKey: "protectsLayout")
        if on { saveLayout() }
    }

    /// 지금 연결된 화면 조합의 배치를 기억하고 있는지. 기억한 조합만 보호한다.
    public var remembersLayout: Bool { layouts.layout(for: displays.map(\.id)) != nil }

    /// 지금 연결된 화면 조합의 배치를 기억한다. 다른 조합의 기억은 그대로 둔다.
    public func rememberLayout() { saveLayout() }

    /// 지금 연결된 화면 조합의 배치를 기억해 두었는데 달라졌으면 되돌린다.
    public func checkLayout() {
        guardTask?.cancel()
        guard protectsLayout else { return }
        guardTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.trial == nil, self.protectsLayout,
                  let current = try? await self.controller.displays(),
                  let saved = self.layouts.layout(for: current.map(\.id)),
                  current.contains(where: { DisplaySystem.placement(of: $0.displayID) != saved[$0.id] })
            else { return }
            // 다른 앱과 서로 되돌리기를 반복하지 않도록 1분에 세 번까지만 시도한다.
            self.recentRestores.removeAll { $0.timeIntervalSinceNow < -60 }
            guard self.recentRestores.count < 3 else {
                self.message = "배치가 계속 바뀌어 배치 보호를 잠시 멈췄습니다."
                return
            }
            self.recentRestores.append(Date())
            self.displays = current
            do { try self.place(saved) } catch { self.message = error.localizedDescription }
        }
    }

    /// 앱에서 바꾼 것은 되돌릴 대상이 아니므로 기억해 둔 배치에 반영한다.
    private func layoutChangedByUser() { if protectsLayout, remembersLayout { saveLayout() } }

    private func saveLayout() {
        layouts.remember(Dictionary(uniqueKeysWithValues: displays.map {
            ($0.id, DisplaySystem.placement(of: $0.displayID))
        }))
        Self.save(layouts, "layouts")
    }

    private func place(_ placements: [String: Placement]) throws {
        var targets: [CGDirectDisplayID: Placement] = [:]
        for display in displays { targets[display.displayID] = placements[display.id] }
        guard targets.contains(where: { DisplaySystem.placement(of: $0.key) != $0.value }) else { return }
        try DisplaySystem.apply(targets)
    }

    // MARK: 가상 화면

    public func addVirtualScreen(name: String, width: Int, height: Int, hiDPI: Bool) async {
        let id = (virtualConfigs.map(\.id).max() ?? 0) + 1
        let config = VirtualScreenConfig(
            id: id, name: name, width: width, height: height, hiDPI: hiDPI, isOn: true)
        virtualConfigs.append(config)
        await turnOn(config)
        await refresh()
    }

    public func setVirtualScreen(_ config: VirtualScreenConfig, on: Bool) async {
        guard let index = virtualConfigs.firstIndex(where: { $0.id == config.id }) else { return }
        virtualConfigs[index].isOn = on
        if on { await turnOn(virtualConfigs[index]) } else { screens.turnOff(config.id) }
        Self.save(virtualConfigs, "virtualScreens")
    }

    public func deleteVirtualScreen(_ config: VirtualScreenConfig) {
        screens.turnOff(config.id)
        virtualConfigs.removeAll { $0.id == config.id }
        Self.save(virtualConfigs, "virtualScreens")
    }

    private func turnOn(_ config: VirtualScreenConfig) async {
        do { try await screens.turnOn(config) } catch {
            message = error.localizedDescription
            if let index = virtualConfigs.firstIndex(where: { $0.id == config.id }) { virtualConfigs[index].isOn = false }
        }
        Self.save(virtualConfigs, "virtualScreens")
    }

    // MARK: 다른 방향이나 크기로 보여주기

    public func relayRotation(of display: Display) -> Int { relays[display.id]?.rotation ?? 0 }
    public func relayScale(of display: Display) -> Double { relays[display.id]?.scale ?? 1 }

    /// 고를 수 있는 크기. 화면의 픽셀 수와 고른 방향에 맞춘다.
    public func relaySizes(for display: Display) -> [(scale: Double, size: ScreenMode.Size)] {
        guard let pixels = DisplaySystem.pixelSize(of: display.displayID) else { return [] }
        let turned = relays[display.id]?.isTurned ?? false
        return RelayConfig.scales.map { ($0, RelayConfig.size(for: pixels, turned: turned, scale: $0)) }
    }

    /// 화면을 쓸 방향(0, 90, 270)이나 크기를 바꾼다. 주지 않은 것은 그대로 둔다.
    public func setRelay(rotation: Int? = nil, scale: Double? = nil, on display: Display) async {
        let previous = relays[display.id]
        var config = previous ?? RelayConfig(number: (relays.values.map(\.number).max() ?? 0) + 1)
        if let rotation { config.rotation = rotation }
        if let scale { config.scale = scale }
        guard config != previous, config.isActive || previous != nil else { return }
        // 그림을 옮겨 보여주려면 화면 기록 권한이 있어야 한다. 없으면 설정도 바꾸지 않는다.
        if config.isActive, !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            message = Self.relayNeedsPermission
            return
        }
        relays[display.id] = config
        Self.save(relays, "relays")
        message = nil
        await refresh()
    }

    /// 그림을 보여주지 못했을 때 앱이 부른다. 화면을 원래대로 돌려놓고 이유를 알린다.
    public func relayFailed(_ link: RelayLink, because reason: String) async {
        guard relayLinks.contains(where: { $0.id == link.id }) else { return }
        resetRelay(link.id)
        await refresh()
        message = reason
    }

    private static let relayNeedsPermission =
        "방향이나 크기를 바꿔 보여주려면 시스템 설정 > 개인정보 보호 및 보안 > 화면 기록에서 DimSum을 허용한 뒤 앱을 다시 켜 주세요."

    private func resetRelay(_ id: String) {
        relays[id]?.rotation = 0
        relays[id]?.scale = 1
        Self.save(relays, "relays")
    }

    /// 설정과 연결된 화면에 맞춰 가상 화면을 만들거나 치운다.
    private func syncRelays() async {
        // 화면을 만드는 사이에 또 불리면, 하던 일을 마친 뒤에 한 번 더 맞춘다.
        guard !isSyncingRelays else {
            relaysNeedSync = true
            return
        }
        isSyncingRelays = true
        defer { isSyncingRelays = false }
        var passes = 0
        repeat {
            relaysNeedSync = false
            if await syncRelaysOnce() {
                // 가상 화면이 생기거나 사라졌으므로 화면 목록을 다시 읽고 한 번 더 확인한다.
                await readDisplays()
                relaysNeedSync = true
                if relayMovedScreen { layoutChangedByUser() }
                relayMovedScreen = false
            }
            passes += 1
        } while relaysNeedSync && passes < 5
    }

    /// 바뀐 것이 있으면 true.
    private func syncRelaysOnce() async -> Bool {
        var changed = false
        for link in relayLinks {
            let config = relays[link.id]
            // 다시 연결된 화면은 번호가 달라지고, 모양을 바꾸면 가상 화면이 달라지므로 치우고 새로 만든다.
            let isShown = displays.contains { $0.id == link.id && $0.displayID == link.target }
            if let config, config.isActive, config.serial == link.serial, isShown {
                if let index = relayLinks.firstIndex(of: link), link.rotation != config.rotation {
                    relayLinks[index].rotation = config.rotation
                }
            } else {
                await endRelay(link)
                changed = true
            }
        }
        for (id, config) in relays where config.isActive && !relayLinks.contains(where: { $0.id == id }) {
            guard let target = displays.first(where: { $0.id == id }) else { continue }
            guard CGPreflightScreenCaptureAccess() else {
                message = Self.relayNeedsPermission
                continue
            }
            do {
                relayLinks.append(try await beginRelay(config, on: target))
            } catch {
                resetRelay(id)
                message = error.localizedDescription
            }
            changed = true
        }
        return changed
    }

    private func beginRelay(_ config: RelayConfig, on target: Display) async throws -> RelayLink {
        guard let pixels = DisplaySystem.pixelSize(of: target.displayID) else {
            throw DisplayError(errorDescription: "\(target.name) 화면의 크기를 알 수 없습니다.")
        }
        let size = RelayConfig.size(for: pixels, turned: config.isTurned, scale: config.scale)
        let screen = VirtualScreenConfig(
            id: config.serial, name: "\(target.name) · DimSum", width: size.width, height: size.height,
            hiDPI: true, isOn: true)
        do {
            try await screens.turnOn(screen) { source, before in
                Self.relayPlacements(source: source, target: target.displayID, before: before)
            }
        } catch {
            screens.turnOff(screen.id)
            throw error
        }
        guard let source = screens.displayID(of: screen) else {
            throw DisplayError(errorDescription: "가상 화면을 만들지 못했습니다.")
        }
        return RelayLink(
            id: target.id, source: source, target: target.displayID, rotation: config.rotation, serial: config.serial)
    }

    /// 가상 화면이 생긴 뒤의 배치. `before`는 만들기 전의 배치다.
    private static func relayPlacements(
        source: CGDirectDisplayID, target: CGDirectDisplayID, before: [CGDirectDisplayID: Placement]
    ) -> [CGDirectDisplayID: Placement] {
        // 같은 조합을 쓴 적이 있으면 macOS가 그때의 배치를 되살린다. 보여줄 화면이 이미 비켜나 있으면 그대로 둔다.
        let now = Dictionary(uniqueKeysWithValues: DisplaySystem.onlineDisplays().map { ($0, CGDisplayBounds($0)) })
        if let frame = now[target],
           RelayConfig.isTuckedAway(frame, among: now.filter { $0.key != target }.map(\.value)) {
            return now.mapValues { Placement(x: Int($0.minX), y: Int($0.minY), mode: nil) }
        }
        // 처음이면 가상 화면을 보여줄 화면이 있던 자리에 놓고, 보여줄 화면은 모서리로 비켜 놓는다.
        func frame(_ id: CGDirectDisplayID) -> CGRect {
            CGRect(origin: CGPoint(x: before[id]?.x ?? 0, y: before[id]?.y ?? 0), size: CGDisplayBounds(id).size)
        }
        let others = before.keys.filter { $0 != target }.map(frame)
        let size = CGDisplayBounds(source).size
        let origin = RelayConfig.origin(for: size, replacing: frame(target), among: others)
        let corner = RelayConfig.corner(
            for: frame(target).size, beside: CGRect(origin: origin, size: size), among: others)
        var placements = before
        placements[source] = Placement(x: Int(origin.x), y: Int(origin.y), mode: nil)
        placements[target] = Placement(x: Int(corner.x), y: Int(corner.y), mode: before[target]?.mode)
        return placements
    }

    private func endRelay(_ link: RelayLink) async {
        relayLinks.removeAll { $0.id == link.id }
        let frames = Dictionary(uniqueKeysWithValues: DisplaySystem.onlineDisplays().map { ($0, CGDisplayBounds($0)) })
        screens.turnOff(link.serial)
        // 보여주던 화면이 아직 연결돼 있으면, 가상 화면이 사라진 뒤에 그 자리로 옮긴다.
        guard let relay = frames[link.source], let target = frames[link.target] else { return }
        for _ in 0..<30 where DisplaySystem.onlineDisplays().contains(link.source) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(300))
        let online = DisplaySystem.onlineDisplays()
        guard online.contains(link.target), !online.contains(link.source) else { return }
        let others = frames.filter { $0.key != link.source && $0.key != link.target && online.contains($0.key) }
        let origin = RelayConfig.origin(for: target.size, replacing: relay, among: Array(others.values))
        var placements = others.mapValues { Placement(x: Int($0.minX), y: Int($0.minY), mode: nil) }
        placements[link.target] = Placement(x: Int(origin.x), y: Int(origin.y), mode: nil)
        // macOS가 거부하면 macOS가 정한 배치를 그대로 둔다.
        if (try? DisplaySystem.apply(placements)) != nil { relayMovedScreen = true }
    }

    // MARK: 저장

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
