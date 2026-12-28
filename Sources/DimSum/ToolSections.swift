import DisplayCore
import ServiceManagement
import SwiftUI

struct PresetSection: View {
    @ObservedObject var app: AppModel
    @State private var name = ""

    var body: some View {
        Fold(title: "프리셋", id: "프리셋") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(app.presets) { preset in
                    HStack {
                        Button(preset.name) { Task { await app.applyPreset(preset) } }
                        Spacer()
                        DeleteButton { app.deletePreset(preset) }
                    }
                }
                HStack {
                    TextField("이름 (예: 강의용)", text: $name)
                    Button("현재 상태 저장") {
                        let title = name
                        name = ""
                        Task { await app.savePreset(named: title) }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("밝기, 색상, 해상도, 주사율, 배치를 함께 저장합니다.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct VirtualScreenSection: View {
    @ObservedObject var app: AppModel

    private let sizes = [(1920, 1080), (2560, 1440), (3840, 2160), (2560, 1600), (1080, 1920)]

    var body: some View {
        Fold(title: "가상 화면", id: "가상 화면") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(app.virtualConfigs) { config in
                    HStack {
                        Toggle(config.name, isOn: Binding(
                            get: { config.isOn }, set: { on in Task { await app.setVirtualScreen(config, on: on) } }))
                        Spacer()
                        DeleteButton { app.deleteVirtualScreen(config) }
                    }
                }
                Menu("가상 화면 추가") {
                    ForEach(sizes.indices, id: \.self) { index in
                        let (width, height) = sizes[index]
                        Button("\(String(width)) × \(String(height)) HiDPI") {
                            Task {
                                await app.addVirtualScreen(
                                    name: "가상 \(width)×\(height)", width: width, height: height, hiDPI: true)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct SettingsSection: View {
    @ObservedObject var app: AppModel
    @ObservedObject var keys: MediaKeys
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @AppStorage("showsMenuBarBrightness") private var showsMenuBarBrightness = true

    var body: some View {
        Fold(title: "설정", id: "설정") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("로그인할 때 자동으로 실행", isOn: Binding(get: { opensAtLogin }, set: setLogin))
                ErrorLabel(message: loginError)
                Toggle("메뉴바에 밝기 숫자 표시", isOn: $showsMenuBarBrightness)
                Toggle("F1·F2와 밝기·음량 키 사용", isOn: Binding(get: { keys.isOn }, set: { keys.setOn($0) }))
                if keys.needsPermission {
                    ErrorLabel(message: "키보드의 전용 밝기·음량 키를 쓰려면 입력 모니터링에서 DimSum을 허용해 주세요.")
                    Button("입력 모니터링 설정 열기") {
                        NSWorkspace.shared.open(URL(
                            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
                    }
                    .controlSize(.small)
                }
                Toggle("120Hz가 넘는 모니터를 120Hz로 제한", isOn: Binding(
                    get: { app.limitsAutomatically }, set: { on in Task { await app.setLimitsAutomatically(on) } }))
                Toggle("모니터 배치 보호", isOn: Binding(
                    get: { app.protectsLayout }, set: { app.setProtectsLayout($0) }))
                if app.protectsLayout, !app.remembersLayout {
                    HStack {
                        Text("지금 연결된 화면 조합은 아직 기억하지 않았습니다.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("지금 배치 기억") { app.rememberLayout() }.controlSize(.small)
                    }
                }
                Text("연결된 화면 조합마다 위치와 해상도를 따로 기억했다가, 바뀌면 되돌립니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = "자동 실행을 바꾸지 못했습니다: \(error.localizedDescription)" }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct DeleteButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .accessibilityLabel("삭제")
    }
}
