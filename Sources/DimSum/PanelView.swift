import DisplayCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var app: AppModel
    let brightness: BrightnessModel
    let keys: MediaKeys
    let panel: PanelState
    /// 작은 화면에서 다 들어가지 않을 때, 아래쪽을 보고 있는지.
    @State private var isLowered = false
    @State private var overflows = false

    static let width: CGFloat = 330
    /// 아래쪽 단축키 안내와 종료 버튼이 차지하는 높이.
    private static let footerHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            if let trial = app.trial { TrialBar(app: app, trial: trial) }
            if app.isLimiting {
                Label("모니터를 다시 연결하는 중… 화면이 잠깐 꺼질 수 있습니다.", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .padding(12)
            }
            FittingArea(limit: contentLimit, lowered: isLowered ? 1 : 0) {
                content
                    .padding(16)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: Bool.self) { $0.size.height > contentLimit } action: { overflows = $0 }
            }
            .clipped()
            .onChange(of: overflows) { if !overflows { isLowered = false } }
            Divider()
            HStack {
                Text("⌃⌥⌘↑ / ⌃⌥⌘↓").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if overflows {
                    Button { withAnimation(.easeInOut(duration: 0.24)) { isLowered.toggle() } } label: {
                        Label(isLowered ? "위로" : "아래로", systemImage: isLowered ? "chevron.up" : "chevron.down")
                    }
                    .controlSize(.small)
                }
                Button("종료") { NSApp.terminate(nil) }.controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: Self.width)
        .environment(panel)
    }

    private var contentLimit: CGFloat { max(panel.maximumHeight - Self.footerHeight, 200) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            MonitorSection(app: app, brightness: brightness)
            ErrorLabel(message: app.message)
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                PresetSection(app: app)
                VirtualScreenSection(app: app)
                SettingsSection(app: app, keys: keys)
            }
        }
    }
}

/// 밝기 슬라이더와 모니터 목록. 밝기를 끄는 동안 패널의 다른 부분까지 다시 그리지 않도록 따로 둔다.
private struct MonitorSection: View {
    @ObservedObject var app: AppModel
    @ObservedObject var brightness: BrightnessModel

    private let presets = [0.2, 0.4, 0.6, 0.8, 1.0]

    var body: some View {
        if let overall = brightness.overall {
            VStack(alignment: .leading, spacing: 8) {
                LevelRow(title: "전체 밝기", value: overall, titleWidth: 76, range: Brightness.range, set: brightness.setAll)
                    .font(.headline)
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { preset in
                        Button { brightness.setAll(preset) } label: {
                            Text(percent(preset)).frame(maxWidth: .infinity)
                        }
                    }
                }
                .controlSize(.small)
            }
            Divider()
            ForEach(brightness.items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    LevelRow(title: item.display.name, value: item.value, titleWidth: 76, range: Brightness.range) {
                        brightness.set($0, for: item.id)
                    }
                    if let detail = app.details[item.id] { DetailSection(app: app, detail: detail) }
                }
            }
        } else if brightness.errorMessage == nil {
            Text("모니터를 찾는 중…").foregroundStyle(.secondary)
        }

        ForEach(app.disconnected) { display in
            HStack {
                Text("\(display.name) 연결 해제됨").foregroundStyle(.secondary)
                Spacer()
                Button("다시 연결") { app.reconnect(display) }.controlSize(.small)
            }
        }
        ErrorLabel(message: brightness.errorMessage)
    }
}

func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

/// 내용이 한도보다 길면 잘라서 위쪽이나 아래쪽을 보여준다.
private struct FittingArea: Layout {
    let limit: CGFloat
    var lowered: CGFloat

    var animatableData: CGFloat {
        get { lowered }
        set { lowered = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        let size = ProposedViewSize(width: bounds.width, height: nil)
        let hidden = max(content.sizeThatFits(size).height - bounds.height, 0)
        content.place(at: CGPoint(x: bounds.minX, y: bounds.minY - hidden * lowered), proposal: size)
    }
}

/// 이름, 슬라이더, 값을 한 줄에 놓는다.
struct LevelRow: View {
    let title: String
    let value: Double
    var titleWidth: CGFloat = 54
    var range: ClosedRange<Double> = 0...1
    var text: (Double) -> String = percent
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(title)
                .frame(width: titleWidth, alignment: .leading)
            Slider(value: Binding(
                get: { min(max(value, range.lowerBound), range.upperBound) }, set: set), in: range)
                .labelsHidden()
                .accessibilityLabel(title)
            Text(text(value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
    }
}

struct ErrorLabel: View {
    let message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct TrialBar: View {
    let app: AppModel
    let trial: AppModel.Trial

    var body: some View {
        VStack(spacing: 8) {
            Text(trial.title).font(.headline)
            Text("\(trial.secondsLeft)초 뒤 이전 설정으로 돌아갑니다.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("되돌리기") { app.endTrial(keep: false) }
                Button("유지") { app.endTrial(keep: true) }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.quaternary, in: UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14))
    }
}
