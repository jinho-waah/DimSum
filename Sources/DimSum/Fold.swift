import SwiftUI

/// 줄 어디를 눌러도 아래로 펼쳐지는 접기 영역. 한 번에 하나만 열려서 패널이 화면 높이를 넘지 않는다.
///
/// 내용은 열려 있는 동안에만 만든다. 접힌 구역의 슬라이더까지 매 장면 옮기면 움직임이 끊기기 때문이다.
struct Fold<Content: View>: View {
    private struct Motion {
        /// 첫 장면이 실제로 그려진 때. 내용을 만드는 시간이 움직임을 건너뛰게 하지 않도록 그때부터 잰다.
        var start: Date?
        let from: CGFloat
        let to: CGFloat
    }

    let title: String
    let id: String
    @ViewBuilder let content: () -> Content

    @Environment(PanelState.self) private var panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 멈춰 있을 때의 높이.
    @State private var height: CGFloat = 0
    @State private var fullHeight: CGFloat = 0
    @State private var motion: Motion?

    private static var duration: TimeInterval { 0.24 }
    private var isOpen: Bool { panel.openSection == id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { panel.openSection = isOpen ? nil : id } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeInOut(duration: Self.duration), value: isOpen)
                        .frame(width: 10)
                    Text(title)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "펼쳐짐" : "접힘")

            if isOpen || height > 0 || motion != nil {
                TimelineView(.animation(paused: motion == nil)) { timeline in
                    content()
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                            fullHeight = measured
                            if isOpen { move(to: measured) }
                        }
                        .frame(height: height(at: timeline.date), alignment: .top)
                        .clipped()
                        .onChange(of: timeline.date) { _, now in advance(to: now) }
                }
                .allowsHitTesting(isOpen)
            }
        }
        .onChange(of: isOpen) {
            // 처음 여는 경우에는 내용을 만든 뒤 크기가 정해지면 그때 움직인다.
            if !isOpen { move(to: 0) } else if height > 0 || motion != nil { move(to: fullHeight) }
        }
    }

    private func move(to target: CGFloat) {
        let now = Date()
        let current = height(at: now)
        guard !reduceMotion, abs(current - target) > 0.5 else {
            motion = nil
            height = target
            return
        }
        motion = Motion(start: motion == nil ? nil : now, from: current, to: target)
    }

    private func height(at now: Date) -> CGFloat {
        guard let motion else { return height }
        let elapsed = motion.start.map(now.timeIntervalSince) ?? 0
        let t = min(max(elapsed / Self.duration, 0), 1)
        return motion.from + (motion.to - motion.from) * (t * t * (3 - 2 * t))
    }

    private func advance(to now: Date) {
        guard let motion else { return }
        guard let start = motion.start else {
            self.motion?.start = now
            return
        }
        guard now.timeIntervalSince(start) >= Self.duration else { return }
        height = motion.to
        self.motion = nil
    }
}
