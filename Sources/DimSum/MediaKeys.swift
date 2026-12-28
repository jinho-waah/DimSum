import AppKit
import Carbon.HIToolbox
import CoreAudio
import DisplayCore

/// 키보드로 모니터의 밝기와 음량을 조절한다.
///
/// 같은 F1을 눌러도 키보드에 따라 일반 F1을 보내기도 하고 전용 밝기 키를 보내기도 한다.
/// 일반 F1/F2는 권한 없이 받을 수 있지만, 전용 키를 받으려면 입력 모니터링 권한이 필요하다.
/// 전용 키 이벤트만 듣고, 글자 입력은 받지 않는다.
@MainActor
final class MediaKeys: ObservableObject {
    @Published private(set) var isOn = UserDefaults.standard.object(forKey: "mediaKeys") as? Bool ?? true
    @Published private(set) var needsPermission = false

    private static let dedicatedKey = "hasBrightnessKeys"

    /// 두 번째 값은 macOS도 같은 키를 직접 처리하는지다. 전용 밝기 키가 그렇다.
    private let action: (MediaKey, Bool) -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var waiting: Task<Void, Never>?
    private var functionKeys: [UInt32] = []

    init(action: @escaping (MediaKey, Bool) -> Void) { self.action = action }

    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: "mediaKeys")
        if on { start() } else { stop() }
    }

    func start() {
        guard isOn, tap == nil else { return }
        if functionKeys.isEmpty, !UserDefaults.standard.bool(forKey: Self.dedicatedKey) {
            functionKeys = [(kVK_F1, MediaKey.brightnessDown), (kVK_F2, .brightnessUp)].compactMap { code, key in
                HotKeys.shared.register(code, modifiers: 0) { [weak self] in self?.action(key, false) }
            }
        }
        needsPermission = !CGPreflightListenEventAccess()
        guard needsPermission else { return install() }
        // macOS가 안내 창을 띄우고 입력 모니터링 목록에 앱을 넣는다.
        CGRequestListenEventAccess()
        waiting?.cancel()
        waiting = Task { [weak self] in
            while !CGPreflightListenEventAccess() {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
            }
            self?.needsPermission = false
            self?.install()
        }
    }

    private func stop() {
        waiting?.cancel()
        needsPermission = false
        releaseFunctionKeys()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        (tap, source) = (nil, nil)
    }

    private func releaseFunctionKeys() {
        functionKeys.forEach(HotKeys.shared.unregister)
        functionKeys = []
    }

    private func install() {
        let systemDefined = CGEventMask(1 << NSEvent.EventType.systemDefined.rawValue)
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: systemDefined,
            callback: { _, type, event, context in
                if let context {
                    let keys = Unmanaged<MediaKeys>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated { keys.receive(type, event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { needsPermission = true; return }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let event = NSEvent(cgEvent: event), event.subtype.rawValue == 8,
              let (key, isDown) = MediaKey.decode(event.data1), isDown
        else { return }
        switch key {
        case .brightnessUp, .brightnessDown:
            // 전용 밝기 키가 있는 키보드면 일반 F1/F2는 엑셀 같은 다른 앱이 쓰도록 놓아준다.
            UserDefaults.standard.set(true, forKey: Self.dedicatedKey)
            releaseFunctionKeys()
        case .volumeUp, .volumeDown, .mute:
            // 소리가 스피커나 헤드폰으로 나갈 때는 macOS의 음량 조절에 맡긴다.
            guard Self.soundGoesToMonitor else { return }
        }
        action(key, true)
    }

    private static var soundGoesToMonitor: Bool {
        func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
        }
        let transport = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
            .flatMap { read($0, kAudioDevicePropertyTransportType) }
        return transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort
    }
}
