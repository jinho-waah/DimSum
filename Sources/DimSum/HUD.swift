import AppKit
import SwiftUI

/// 단축키를 눌렀을 때 잠깐 나타나는 밝기·음량 표시.
@MainActor
final class HUD {
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(_ symbol: String, _ value: Double?) {
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(rootView: HUDView(symbol: symbol, value: value))
        if let frame = NSScreen.screens.first?.visibleFrame {
            panel.setFrame(NSRect(x: frame.midX - 120, y: frame.minY + 80, width: 240, height: 52), display: true)
        }
        panel.orderFrontRegardless()
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }
}

struct HUDView: View {
    let symbol: String
    let value: Double?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 22)
            if let value {
                ProgressView(value: min(max(value, 0), 1))
                Text(percent(value)).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
