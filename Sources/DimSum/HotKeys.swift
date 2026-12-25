import Carbon.HIToolbox

/// 손쉬운 사용 권한 없이 동작하는 전역 단축키.
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    static let controlOptionCommand = cmdKey | optionKey | controlKey

    private var actions: [UInt32: () -> Void] = [:]
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1

    private init() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            MainActor.assumeIsolated { HotKeys.shared.actions[id.id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// 등록한 단축키의 번호. 다른 앱이 이미 독점하고 있으면 nil.
    @discardableResult
    func register(_ keyCode: Int, modifiers: Int, action: @escaping () -> Void) -> UInt32? {
        let id = nextID
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers),
            EventHotKeyID(signature: 0x4443_544C, id: id), GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return nil }
        nextID += 1
        references[id] = reference
        actions[id] = action
        return id
    }

    func unregister(_ id: UInt32) {
        if let reference = references.removeValue(forKey: id) { UnregisterEventHotKey(reference) }
        actions[id] = nil
    }
}
