import AppKit

/// 감마 테이블이 먹지 않는 화면(사이드카로 연결한 iPad, AirPlay)을 반투명한 검은 창으로 덮어 어둡게 한다.
/// 원래보다 밝게는 할 수 없다. 앱이 꺼지면 창도 사라지므로 화면이 어두운 채로 남지 않는다.
@MainActor
final class ScreenShade {
    static let shared = ScreenShade()

    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private var observer: NSObjectProtocol?

    /// `dim`은 남길 밝기(0...1)다. 1이면 막을 걷는다.
    func set(dim: Double, on displayID: CGDirectDisplayID) {
        guard dim < 1, let screen = Self.screen(displayID) else { return remove(displayID) }
        let window = windows[displayID] ?? makeWindow()
        windows[displayID] = window
        window.alphaValue = 1 - max(dim, 0)
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        guard observer == nil else { return }
        // 해상도나 배치가 바뀌면 화면에 다시 맞추고, 화면이 사라졌으면 막도 치운다.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.fit() } }
    }

    private func fit() {
        for (displayID, window) in windows {
            if let screen = Self.screen(displayID) { window.setFrame(screen.frame, display: true) } else { remove(displayID) }
        }
    }

    private func remove(_ displayID: CGDirectDisplayID) {
        windows.removeValue(forKey: displayID)?.close()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        // 메뉴 막대와 전체 화면 앱까지 덮어야 화면 전체가 고르게 어두워진다.
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return window
    }

    private static func screen(_ displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first {
            $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == displayID
        }
    }
}
