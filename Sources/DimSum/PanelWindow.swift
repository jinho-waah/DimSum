import AppKit
import Observation
import SwiftUI

/// 패널이 놓인 화면에 맞춘 최대 높이, 펼쳐진 구역, 실제로 그려진 패널의 크기.
@MainActor
@Observable
final class PanelState {
    var maximumHeight: CGFloat = 800
    var openSection: String?
    @ObservationIgnored var size = CGSize.zero
}

/// 메뉴 막대 아이콘 아래에 뜨는 패널.
///
/// NSPopover는 내용이 펼쳐질 때마다 창 크기를 다시 잡느라 장면을 놓친다. 여기서는 창을 투명하게
/// 화면 높이만큼 고정해 두고 안쪽 패널만 늘였다 줄인다. 투명한 부분의 클릭은 아래 앱으로 넘어간다.
@MainActor
final class PanelWindow: NSPanel {
    /// 그림자가 잘리지 않도록 패널 둘레에 두는 여백.
    fileprivate static let margin: CGFloat = 24
    private static let gap: CGFloat = 6

    private let state: PanelState
    private weak var button: NSStatusBarButton?
    private var clickMonitor: Any?
    private var closedByClickOnButton = false

    private(set) var isShown = false

    init<Content: View>(state: PanelState, @ViewBuilder content: () -> Content) {
        self.state = state
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 800),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        title = "DimSum"
        let host = NSHostingView(rootView: PanelChrome(state: state, content: content()))
        host.sizingOptions = []
        contentView = host
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // 프리셋 이름을 입력하려면 키보드를 받아야 한다.
    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    override func sendEvent(_ event: NSEvent) {
        // 그림자가 드리운 여백은 완전히 투명하지 않아 클릭이 이 창으로 온다. 바깥을 누른 것으로 본다.
        if event.type == .leftMouseDown || event.type == .rightMouseDown, !panelFrame.contains(event.locationInWindow) {
            return dismiss()
        }
        super.sendEvent(event)
    }

    /// 처음 열 때 멈칫하지 않도록 화면에 띄우지 않고 내용을 미리 만들어 둔다.
    func prepare() {
        guard !isShown else { return }
        layoutIfNeeded()
        displayIfNeeded()
    }

    func toggle(below button: NSStatusBarButton) {
        // 열린 상태에서 아이콘을 누르면 바깥 클릭으로 먼저 닫힌다. 그 클릭이 다시 열지 않게 한다.
        let wasClosedByThisClick = closedByClickOnButton
        closedByClickOnButton = false
        if isShown { dismiss() } else if !wasClosedByThisClick { show(below: button) }
    }

    func show(below button: NSStatusBarButton) {
        guard !isShown else { return }
        self.button = button
        isShown = true
        place()
        alphaValue = 0
        makeKeyAndOrderFront(nil)
        fade(to: 1)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closedByClickOnButton = self.buttonFrame?.contains(NSEvent.mouseLocation) ?? false
                self.dismiss()
            }
        }
    }

    func dismiss() {
        guard isShown else { return }
        isShown = false
        clickMonitor.map(NSEvent.removeMonitor)
        clickMonitor = nil
        fade(to: 0) { [weak self] in
            if self?.isShown == false { self?.orderOut(nil) }
        }
    }

    private var buttonFrame: NSRect? {
        guard let button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    /// 창 안에서 패널이 실제로 보이는 영역.
    private var panelFrame: NSRect {
        NSRect(
            x: Self.margin, y: frame.height - state.size.height, width: state.size.width, height: state.size.height)
    }

    /// 아이콘 가운데에 맞추되 화면 밖으로 나가지 않게 놓는다.
    @objc private func place() {
        guard isShown, let anchor = buttonFrame, let screen = button?.window?.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let top = min(anchor.minY - Self.gap, area.maxY)
        let width = PanelView.width + Self.margin * 2
        let left = min(max(anchor.midX - width / 2, area.minX - Self.margin + 8), area.maxX + Self.margin - 8 - width)
        let height = top - area.minY
        if state.maximumHeight != height - Self.margin { state.maximumHeight = height - Self.margin }
        setFrame(NSRect(x: left, y: area.minY, width: width, height: height), display: true)
    }

    private func fade(to alpha: CGFloat, then done: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = alpha
        } completionHandler: { MainActor.assumeIsolated { done?() } }
    }
}

private struct PanelChrome<Content: View>: View {
    let state: PanelState
    let content: Content

    var body: some View {
        content
            .background { Backdrop() }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { state.size = $0 }
            .padding(.horizontal, PanelWindow.margin)
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// 패널의 배경, 둥근 테두리, 그림자. 크기가 바뀔 때마다 도형을 다시 그리지 않도록 레이어 속성만 쓴다.
private struct Backdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> BackdropView { BackdropView() }
    func updateNSView(_ view: BackdropView, context: Context) {}
}

private final class BackdropView: NSView {
    static let radius: CGFloat = 14
    private let effect = NSVisualEffectView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowOpacity = 0.28
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = Self.radius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        addSubview(effect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        effect.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: min(Self.radius, bounds.width / 2),
            cornerHeight: min(Self.radius, bounds.height / 2), transform: nil)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            effect.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        }
    }
}
