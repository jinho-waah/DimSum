import AppKit
import Carbon.HIToolbox
import Combine
import DisplayCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let app = AppModel()
    private let hud = HUD()
    private lazy var keys = MediaKeys { [weak self] in self?.handle($0, systemActsToo: $1) }
    private var model: BrightnessModel { app.brightness }
    private let panelState = PanelState()
    private lazy var panel = PanelWindow(state: panelState) {
        PanelView(app: app, brightness: app.brightness, keys: keys, panel: panelState)
    }
    private var statusItem: NSStatusItem!
    private var subscription: AnyCancellable?
    private var trialSubscription: AnyCancellable?
    private var relaySubscription: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = DumplingIcon.make()
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)

        UserDefaults.standard.register(defaults: ["showsMenuBarBrightness": true])
        let showsBrightness = UserDefaults.standard.publisher(for: \.showsMenuBarBrightness)
        subscription = model.$items.combineLatest(showsBrightness).receive(on: RunLoop.main).sink { [weak self] _, shows in
            guard let self else { return }
            // 숫자 자릿수가 바뀌어도 폭이 같아야 여기에 매달린 패널이 좌우로 흔들리지 않는다.
            let text = (shows ? self.model.overall : nil).map { " " + percent($0).padding(toLength: 4, withPad: "\u{2007}", startingAt: 0) } ?? ""
            if self.statusItem.button?.title != text { self.statusItem.button?.title = text }
        }

        // 확인이 필요한 변경은 패널이 닫혀 있어도 보이도록 연다.
        trialSubscription = app.$trial.map { $0 != nil }.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] isTrying in
                if isTrying { self?.showPanel() }
            }

        relaySubscription = app.$relayLinks.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] links in
            RelayWindow.sync(links) { link, reason in Task { await self?.app.relayFailed(link, because: reason) } }
        }

        for (code, key, name) in [(kVK_UpArrow, MediaKey.brightnessUp, "⌃⌥⌘↑"), (kVK_DownArrow, .brightnessDown, "⌃⌥⌘↓")] {
            let id = HotKeys.shared.register(code, modifiers: HotKeys.controlOptionCommand) { [weak self] in self?.handle(key) }
            if id == nil { NSLog("단축키 등록 실패: %@", name) }
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged), name: NSWorkspace.screensDidWakeNotification, object: nil)
        Task {
            await app.start()
            await app.preloadDetails()
            panel.prepare()
        }
        keys.start()
    }

    /// 연결되거나 깨어난 직후에는 모니터가 아직 응답하지 않을 수 있어 잠시 뒤 한 번 더 확인한다.
    @objc private func screensChanged() {
        refresh()
        app.checkLayout()
        Task {
            try? await Task.sleep(for: .seconds(3))
            await app.refresh()
            await app.prepareConnectedDisplays()
            await app.preloadDetails()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { app.restoreConnections() }

    private func handle(_ key: MediaKey, systemActsToo: Bool = false) {
        switch key {
        case .brightnessUp, .brightnessDown:
            // 전용 밝기 키는 macOS가 내장 화면에 직접 적용하고 표시도 띄운다. 그때는 따라가기만 한다.
            if systemActsToo, model.followSystem() { return }
            model.step(up: key == .brightnessUp)
            if let value = model.overall { hud.show("sun.max.fill", value) }
        case .volumeUp, .volumeDown:
            Task { if let value = await app.stepVolume(up: key == .volumeUp) { hud.show("speaker.wave.2.fill", value) } }
        case .mute:
            Task { if let muted = await app.toggleMute() { hud.show(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", nil) } }
        }
    }

    private func refresh() { Task { await app.refresh() } }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if !panel.isShown { refresh() }
        panel.toggle(below: button)
    }

    private func showPanel() {
        guard let button = statusItem.button, !panel.isShown else { return }
        refresh()
        panel.show(below: button)
    }
}

extension UserDefaults {
    /// 메뉴바 아이콘 옆에 밝기 숫자를 보일지. KVO로 지켜보려면 속성 이름이 저장 키와 같아야 한다.
    @objc dynamic var showsMenuBarBrightness: Bool { bool(forKey: "showsMenuBarBrightness") }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
