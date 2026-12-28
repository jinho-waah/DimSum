import AVFoundation
import AppKit
import DisplayCore
import ScreenCaptureKit

/// 가상 화면의 내용을 실제 화면에 가득 차게, 필요하면 돌려서 보여준다. 화면 기록 권한이 필요하다.
@MainActor
final class RelayWindow: NSObject, SCStreamDelegate {
    private static var open: [String: RelayWindow] = [:]
    private static var observer: NSObjectProtocol?

    private var link: RelayLink
    private let panel: NSPanel
    private let output = FrameOutput()
    private let failed: (RelayLink, String) -> Void
    private var stream: SCStream?
    private var recentStops: [Date] = []

    /// 모델이 알려준 목록에 맞춰 창을 열고 닫는다. 끝내 보여주지 못하면 `failed`로 이유를 알린다.
    static func sync(_ links: [RelayLink], failed: @escaping (RelayLink, String) -> Void) {
        for (id, window) in open {
            let link = links.first { $0.id == id }
            if let link, link.source == window.link.source, link.target == window.link.target {
                // 방향만 바뀌었으면 창은 그대로 두고 그림만 다시 돌린다.
                window.link = link
                window.fit()
            } else {
                window.close()
                open[id] = nil
            }
        }
        for link in links where open[link.id] == nil {
            let window = RelayWindow(link, failed: failed)
            open[link.id] = window
            Task { await window.start() }
        }
        guard observer == nil else { return }
        // 보여줄 화면의 해상도나 위치가 바뀌면 다시 맞춘다.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { open.values.forEach { $0.fit() } } }
    }

    private init(_ link: RelayLink, failed: @escaping (RelayLink, String) -> Void) {
        self.link = link
        self.failed = failed
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .black
        panel.hasShadow = false
        panel.animationBehavior = .none
        // 메뉴 막대와 Dock까지 덮되, 화면을 어둡게 하는 막보다는 아래에 둔다.
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = .black
        output.layer.videoGravity = .resize
        view.layer?.addSublayer(output.layer)
        panel.contentView = view
    }

    private func start() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard Self.open[link.id] === self else { return }
            guard let source = content.displays.first(where: { $0.displayID == link.source }) else {
                throw DisplayError(errorDescription: "가상 화면을 찾을 수 없습니다.")
            }
            let settings = SCStreamConfiguration()
            // 보여줄 화면보다 촘촘하게 찍어도 쓸 데가 없으므로 그 화면의 픽셀 수까지만 찍는다.
            let pixels = DisplaySystem.pixelSize(of: link.source) ?? CGSize(width: source.width, height: source.height)
            let room = DisplaySystem.pixelSize(of: link.target).map {
                isTurned ? CGSize(width: $0.height, height: $0.width) : $0
            }
            let shrink = room.map { min(1, $0.width / pixels.width, $0.height / pixels.height) } ?? 1
            settings.width = Int((pixels.width * shrink).rounded())
            settings.height = Int((pixels.height * shrink).rounded())
            settings.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            settings.showsCursor = true
            // 이 창은 다른 화면에 뜨므로 자기 자신을 찍을 일이 없다. 가상 화면에 있는 것은 모두 보여준다.
            let stream = SCStream(
                filter: SCContentFilter(display: source, excludingWindows: []), configuration: settings, delegate: self)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
            guard Self.open[link.id] === self else {
                try? await stream.stopCapture()
                return
            }
            self.stream = stream
            fit()
            panel.orderFrontRegardless()
        } catch {
            fail(error)
        }
    }

    private var isTurned: Bool { link.rotation % 180 != 0 }

    /// 보여줄 화면을 가득 채우고, 그림은 그 안에서 돌려 놓는다.
    private func fit() {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { $0.deviceDescription[key] as? CGDirectDisplayID == link.target }),
              let view = panel.contentView
        else { return }
        panel.setFrame(screen.frame, display: true)
        let bounds = view.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        output.layer.setAffineTransform(.identity)
        output.layer.bounds = CGRect(
            origin: .zero, size: isTurned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size)
        output.layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        // 레이어 좌표에서는 양수가 반시계 방향이다.
        output.layer.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(link.rotation) * .pi / 180))
        CATransaction.commit()
    }

    private func close() {
        let stream = stream
        self.stream = nil
        panel.close()
        Task { try? await stream?.stopCapture() }
    }

    private func fail(_ error: Error) {
        guard Self.open[link.id] === self else { return }
        close()
        Self.open[link.id] = nil
        failed(link, "화면을 옮겨 보여주지 못했습니다: \(error.localizedDescription)")
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard Self.open[link.id] === self, self.stream === stream else { return }
            self.stream = nil
            // 잠자기에서 깨거나 화면 구성이 바뀔 때 끊길 수 있어 몇 번은 다시 이어 본다.
            recentStops.removeAll { $0.timeIntervalSinceNow < -60 }
            recentStops.append(Date())
            guard recentStops.count <= 3 else { return fail(error) }
            try? await Task.sleep(for: .seconds(1))
            if Self.open[link.id] === self, self.stream == nil { await start() }
        }
    }
}
