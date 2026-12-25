import AVFoundation
import AppKit
import DisplayCore
import ScreenCaptureKit

/// 다른 모니터의 화면을 항상 위에 떠 있는 작은 창으로 보여준다. 화면 기록 권한이 필요하다.
@MainActor
final class PictureInPicture: NSObject, NSWindowDelegate, SCStreamDelegate {
    private static var open: [String: PictureInPicture] = [:]

    private let display: Display
    private let panel: NSPanel
    private let output: FrameOutput
    private var stream: SCStream?

    /// 열지 못했으면 이유를 돌려준다.
    static func open(_ display: Display, title: String) async -> String? {
        if let existing = open[display.id] {
            existing.panel.orderFrontRegardless()
            return nil
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            return "시스템 설정 > 개인정보 보호 및 보안 > 화면 기록에서 DimSum을 허용한 뒤 앱을 다시 켜 주세요."
        }
        let window = PictureInPicture(display, title: title)
        open[display.id] = window
        do {
            try await window.start()
            return nil
        } catch {
            window.panel.close()
            return "PIP를 열지 못했습니다: \(error.localizedDescription)"
        }
    }

    private init(_ display: Display, title: String) {
        self.display = display
        let bounds = CGDisplayBounds(display.displayID)
        let scale = 480 / max(bounds.width, bounds.height)
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered, defer: false)
        output = FrameOutput()
        super.init()
        panel.title = title
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentAspectRatio = size
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let view = NSView()
        view.layer = output.layer
        view.wantsLayer = true
        panel.contentView = view
        panel.center()
    }

    private func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let source = content.displays.first(where: { $0.displayID == display.displayID }) else {
            throw DisplayError(errorDescription: "이 모니터를 캡처할 수 없습니다.")
        }
        // 이 창이 자기 자신을 찍어 무한히 겹쳐 보이지 않도록 우리 앱은 뺀다.
        let ours = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: source, excludingApplications: ours, exceptingWindows: [])
        let settings = SCStreamConfiguration()
        settings.width = source.width
        settings.height = source.height
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let stream = SCStream(filter: filter, configuration: settings, delegate: self)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        try await stream.startCapture()
        self.stream = stream
        panel.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        let stream = stream
        self.stream = nil
        Self.open[display.id] = nil
        Task { try? await stream?.stopCapture() }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in panel.close() }
    }
}

private final class FrameOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let layer = AVSampleBufferDisplayLayer()
    let queue = DispatchQueue(label: "pip.frames", qos: .userInteractive)

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // 화면이 그대로일 때 오는 빈 프레임은 건너뛴다.
        guard type == .screen, buffer.isValid, buffer.imageBuffer != nil else { return }
        if layer.sampleBufferRenderer.status == .failed { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(buffer)
    }
}
