import DisplayCore
import SwiftUI

/// 모니터 한 대의 화면 모드, 하드웨어, 색상 설정.
struct DetailSection: View {
    let app: AppModel
    let detail: DisplayDetail

    var body: some View {
        Fold(title: "세부 설정", id: detail.display.id) {
            VStack(alignment: .leading, spacing: 7) {
                ScreenControls(app: app, detail: detail)
                if detail.kind == .virtualDevice {
                    Divider()
                    RelayControls(app: app, display: detail.display)
                }
                Divider()
                HardwareControls(detail: detail)
                Divider()
                ProfileControl(app: app, detail: detail)
                ColorControls(detail: detail)
                DetailError(detail: detail)
            }
            .task {
                // 펼쳐지는 동안에는 그리는 일만 하도록 움직임이 끝난 뒤에 읽는다.
                guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
                await detail.loadIfStale()
            }
        }
        .font(.callout)
    }
}

// 아래 묶음들은 각자 읽는 값이 바뀔 때만 다시 그려진다. 특히 목록이 긴 선택 상자를
// 슬라이더와 떼어 놓아야 슬라이더가 끊기지 않는다.

private struct DetailError: View {
    let detail: DisplayDetail
    var body: some View { ErrorLabel(message: detail.errorMessage) }
}

private struct ScreenControls: View {
    @ObservedObject var app: AppModel
    let detail: DisplayDetail
    @State private var pipError: String?

    var body: some View {
        let mode = detail.mode
        Choice("해상도", selection: Binding(get: { mode?.size }, set: { size in
            guard let size, let next = DisplaySystem.preferred(size, refresh: mode?.refresh, in: detail.modes)
            else { return }
            app.tryMode(next, on: detail)
        })) {
            ForEach(sizes, id: \.self) { size in
                Text("\(String(size.width)) × \(String(size.height))\(size.hiDPI ? " HiDPI" : "")").tag(Optional(size))
            }
        }
        if (detail.maximumRefresh ?? 0) > 0 {
            Toggle("HiDPI 해상도 더 보기", isOn: Binding(get: { app.hasMoreSizes(detail.display) }, set: { on in
                Task { await app.setMoreSizes(on, on: detail) }
            }))
            .disabled(app.isChangingSizes || app.isLimiting || app.trial != nil)
            .help("글자 크기를 더 세밀하게 고를 수 있도록 HiDPI 해상도를 추가합니다. 같은 모델의 모니터에 모두 적용되고, 바꿀 때 관리자 암호를 묻고 화면이 잠깐 꺼질 수 있습니다.")
        }
        HStack(spacing: 12) {
            Choice("주사율", selection: Binding(get: { mode }, set: { next in
                if let next { app.tryMode(next, on: detail) }
            })) {
                ForEach(detail.modes.filter { $0.size == mode?.size }, id: \.self) { Text("\($0.refresh)Hz").tag(Optional($0)) }
            }
            if let maximum = detail.maximumRefresh, maximum > 121 {
                Choice("상한", titleWidth: 26, selection: Binding(get: { app.refreshLimit(for: detail.display) }, set: { limit in
                    Task { await app.setRefreshLimit(limit, on: detail) }
                })) {
                    Text("제한 없음").tag(Int?.none)
                    ForEach([144, 120].filter { $0 < maximum }, id: \.self) { Text("최대 \($0)Hz").tag(Optional($0)) }
                }
                .disabled(app.isLimiting || app.trial != nil)
                .help("모니터의 최대 주사율은 \(maximum)Hz입니다. 상한을 걸면 디스플레이 파이프를 덜 요청합니다. 바꿀 때 화면이 잠깐 꺼질 수 있습니다.")
            }
        }
        HStack(spacing: 12) {
            Choice("회전", selection: Binding(get: { detail.rotation }, set: { app.setRotation($0, on: detail) })) {
                ForEach([0, 90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
            }
            Choice("미러링", titleWidth: 38, selection: Binding(get: { detail.mirrorSource }, set: { app.mirror(detail, from: $0) })) {
                Text("안 함").tag(CGDirectDisplayID?.none)
                ForEach(app.displays.filter { $0.id != detail.display.id }) { other in
                    Text(app.label(for: other.displayID)).tag(Optional(other.displayID))
                }
            }
        }
        if let pipes = detail.pipes {
            Text("디스플레이 파이프 \(pipes.used)개 사용 중 · 최대 \(pipes.maximum)개 요청 가능")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        HStack(spacing: 6) {
            if detail.supportsHDR {
                Toggle("HDR", isOn: Binding(get: { detail.isHDROn }, set: { app.setHDR($0, on: detail) }))
            }
            Spacer(minLength: 0)
            Button(detail.isMain ? "주 모니터" : "주 모니터로 지정") { app.makeMain(detail) }.disabled(detail.isMain)
            Button("연결 해제") { app.disconnect(detail) }.disabled(app.displays.count < 2)
            Button("PIP") { Task { pipError = await PictureInPicture.open(detail.display, title: app.label(for: detail.display.displayID)) } }
        }
        .controlSize(.small)
        ErrorLabel(message: pipError)
    }

    private var sizes: [ScreenMode.Size] {
        var seen = Set<ScreenMode.Size>()
        return detail.modes.map(\.size).filter { seen.insert($0).inserted }
    }
}

/// iPad처럼 스스로 돌리거나 크기를 바꾸지 못하는 화면을 다른 방향과 크기로 쓴다.
private struct RelayControls: View {
    @ObservedObject var app: AppModel
    let display: Display

    var body: some View {
        let rotation = app.relayRotation(of: display)
        Choice("방향", selection: Binding(get: { rotation }, set: { turn in
            Task { await app.setRelay(rotation: turn, on: display) }
        })) {
            Text("가로").tag(0)
            Text("세로 · 왼쪽으로 돌려 세움").tag(90)
            Text("세로 · 오른쪽으로 돌려 세움").tag(270)
        }
        Choice("크기", selection: Binding(get: { app.relayScale(of: display) }, set: { scale in
            Task { await app.setRelay(scale: scale, on: display) }
        })) {
            ForEach(app.relaySizes(for: display), id: \.scale) { option in
                Text(title(of: option.size, isSharp: option.scale == 1, isTurned: rotation != 0)).tag(option.scale)
            }
        }
        Text("방향이나 크기를 바꾸면 그 모양의 화면을 새로 만들어 이 화면에 옮겨 보여줍니다. 그동안 이 화면에서는 터치와 Apple Pencil을 쓸 수 없고, 이 화면에 있던 창은 가려지니 먼저 다른 화면으로 옮겨 두세요. 화면 기록 권한이 필요합니다.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func title(of size: ScreenMode.Size, isSharp: Bool, isTurned: Bool) -> String {
        if isSharp, !isTurned { return "원래 크기" }
        return "\(String(size.width)) × \(String(size.height))" + (isSharp ? " · 또렷함" : "")
    }
}

private struct HardwareControls: View {
    let detail: DisplayDetail

    var body: some View {
        if !detail.isLoaded { Text("모니터 값을 읽는 중…").foregroundStyle(.secondary) }
        level("대비", .contrast)
        HStack(spacing: 6) {
            level("음량", .volume)
            if let muted = detail.isMuted {
                Button { detail.setMuted(!muted) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 18)
                }
                .buttonStyle(.borderless)
                .help(muted ? "음소거 해제" : "음소거")
                .accessibilityLabel(muted ? "음소거 해제" : "음소거")
            }
        }
        level("빨강", .red)
        level("초록", .green)
        level("파랑", .blue)
        InputControl(detail: detail)
    }

    @ViewBuilder private func level(_ title: String, _ control: HardwareControl) -> some View {
        if let value = detail.levels[control] {
            LevelRow(title: title, value: value) { detail.setLevel($0, for: control) }
        }
    }
}

private struct InputControl: View {
    let detail: DisplayDetail
    @State private var inputToConfirm: UInt8?

    var body: some View {
        if !detail.inputs.isEmpty {
            Choice("입력", selection: Binding(get: { detail.input }, set: { inputToConfirm = $0 })) {
                // 목록에 없는 번호를 현재 입력이라고 답하는 모니터도 있어 함께 보여준다.
                ForEach(detail.inputs + [detail.input].compactMap { $0 }.filter { !detail.inputs.contains($0) }, id: \.self) {
                    Text(MonitorInput.name($0)).tag(Optional($0))
                }
            }
            if let code = inputToConfirm, code != detail.input {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(MonitorInput.name(code))로 바꾸면 이 모니터에서 Mac 화면이 사라질 수 있습니다. 돌아오려면 모니터 버튼을 써야 할 수도 있습니다.")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("취소") { inputToConfirm = nil }
                        Button("전환") { detail.setInput(code); inputToConfirm = nil }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}

private struct ProfileControl: View {
    let app: AppModel
    let detail: DisplayDetail
    @State private var profiles: [ColorProfile] = []

    var body: some View {
        Choice("프로필", selection: Binding(get: { detail.profile }, set: { app.setProfile($0, on: detail) })) {
            Text("기본").tag(URL?.none)
            ForEach(profiles) { Text($0.name).tag(Optional($0.url)) }
        }
        .onAppear { profiles = ColorProfiles.installed() }
    }
}

private struct ColorControls: View {
    let detail: DisplayDetail

    var body: some View {
        adjustment("색온도", \.temperature, -1...1)
        adjustment("감마", \.gamma, -1...1)
        adjustment("화면 대비", \.contrast, -0.5...0.5)
        HStack {
            Toggle("색상 반전", isOn: Binding(get: { detail.image.inverted }, set: { update(\.inverted, $0) }))
            Spacer()
            Button("색상 초기화") { detail.setImage(ImageAdjustments()) }
                .controlSize(.small)
                .disabled(detail.image.isNeutral)
        }
    }

    private func adjustment(
        _ title: String, _ path: WritableKeyPath<ImageAdjustments, Double>, _ range: ClosedRange<Double>
    ) -> some View {
        LevelRow(title: title, value: detail.image[keyPath: path], range: range,
                 text: { String(format: "%+d", Int(($0 * 100).rounded())) }) {
            // 가운데 근처에서는 정확히 원래 상태로 맞춘다.
            update(path, abs($0) < 0.03 ? 0 : $0)
        }
    }

    private func update<T>(_ path: WritableKeyPath<ImageAdjustments, T>, _ value: T) {
        var image = detail.image
        image[keyPath: path] = value
        detail.setImage(image)
    }
}

/// 이름 너비를 맞춰 선택 상자가 가지런히 놓이게 한다.
private struct Choice<Value: Hashable, Options: View>: View {
    let title: String
    let titleWidth: CGFloat
    let selection: Binding<Value>
    let options: Options

    init(
        _ title: String, titleWidth: CGFloat = 38, selection: Binding<Value>, @ViewBuilder options: () -> Options
    ) {
        self.title = title
        self.titleWidth = titleWidth
        self.selection = selection
        self.options = options()
    }

    var body: some View {
        HStack {
            Text(title).lineLimit(1).frame(width: titleWidth, alignment: .leading)
            Picker(title, selection: selection) { options }.labelsHidden()
        }
    }
}
