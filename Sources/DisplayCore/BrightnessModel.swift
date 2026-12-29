import CoreGraphics
import Foundation

@MainActor
public final class BrightnessModel: ObservableObject {
    public struct Item: Identifiable, Equatable {
        public let display: Display
        public var value: Double
        public var id: String { display.id }
    }

    @Published public private(set) var items: [Item] = []
    @Published public private(set) var errorMessage: String?

    private let client: any BrightnessControlling
    private let bounds: (CGDirectDisplayID) -> CGRect
    private var pending: [String: Double] = [:]
    private var writing: Set<String> = []
    private var failures: [String: String] = [:]
    private var refreshID = 0
    /// 키보드의 밝기 키를 누르면 macOS가 직접 바꾸는 화면.
    private var leaders: Set<String> = []
    private var following: Task<Void, Never>?
    private var followsUntil = Date.distantPast
    /// macOS가 밝기를 바꿨다는 신호를 받은 횟수. 읽는 사이에 또 바뀌었는지 가린다.
    private var signals = 0
    private var catchingUp: Task<Void, Never>?
    /// 화면마다 이 앱이 마지막으로 밝기를 쓴 때와 쓴 횟수.
    private var writes: [String: (count: Int, last: Date)] = [:]
    /// 신호를 보고 값을 옮기기 전의 밝기. 밝기 키보다 신호가 먼저 와도 키로 바뀐 것을 알아채는 데 쓴다.
    private var beforeSignals: [String: Double] = [:]

    /// 밝기 키를 뗀 뒤에도 macOS가 밝기를 마저 옮길 시간을 두고 따라간다.
    var followDuration: TimeInterval = 0.6
    var followInterval: Duration = .milliseconds(50)
    /// 이 앱이 쓴 밝기는 곧바로 읽으면 옛 값이 나올 수 있어, 이만큼 지난 뒤에 읽는다.
    var settleDuration: TimeInterval = 0.3
    /// 밝기가 서서히 바뀌는 동안 다시 읽는 간격.
    var signalInterval: Duration = .milliseconds(100)

    public init(
        client: any BrightnessControlling = DisplayController(),
        bounds: @escaping (CGDirectDisplayID) -> CGRect = CGDisplayBounds
    ) {
        self.client = client
        self.bounds = bounds
    }

    /// 전체 슬라이더에 표시할 값. 모니터마다 다르면 평균을 보여준다.
    public var overall: Double? {
        items.isEmpty ? nil : items.map(\.value).reduce(0, +) / Double(items.count)
    }

    public func refresh() async {
        refreshID += 1
        let id = refreshID
        let seen = signals
        do {
            var loaded: [Item] = []
            var led: Set<String> = []
            for display in DisplayLayout.leftToRight(
                try await client.displays().filter { !$0.isVirtual }, bounds: bounds) {
                if await client.followsSystemKeys(display) {
                    led.insert(display.id)
                    // 잠자기나 재연결 뒤에도 신호가 이어지도록 새로 고칠 때마다 다시 등록한다.
                    await client.watchSystemBrightness(of: display) { [weak self] in
                        Task { @MainActor in self?.systemChanged() }
                    }
                }
                loaded.append(Item(display: display, value: try await client.brightness(of: display)))
            }
            // 읽는 사이에 새로 고침이 또 시작됐거나 사용자가 값을 바꿨다면 옛 값으로 덮어쓰지 않는다.
            guard id == refreshID, writing.isEmpty else { return }
            if items != loaded { items = loaded }
            leaders = led
            beforeSignals = [:]
            // 다른 모니터를 읽는 사이에 바뀌었으면 방금 담은 값이 옛것일 수 있다.
            if signals != seen { systemChanged() }
            failures = [:]
            errorMessage = nil
        } catch {
            guard id == refreshID else { return }
            items = []
            errorMessage = error.localizedDescription
        }
    }

    public func setAll(_ value: Double) { set(value, for: Set(items.map(\.id))) }

    public func set(_ value: Double, for id: String) { set(value, for: [id]) }

    private func set(_ value: Double, for ids: Set<String>) {
        refreshID += 1
        let value = Brightness.clamp(value)
        var next = items
        for index in next.indices where ids.contains(next[index].id) {
            next[index].value = value
            pending[next[index].id] = value
            beforeSignals[next[index].id] = nil
        }
        // 여러 대를 바꿔도 화면은 한 번만 다시 그리도록 묶어서 반영한다.
        items = next
        for item in next where ids.contains(item.id) && writing.insert(item.id).inserted {
            Task { await flush(item.display) }
        }
    }

    public func step(up: Bool) {
        guard let overall else { return }
        setAll(Brightness.stepped(from: overall, up: up))
    }

    /// 키보드의 전용 밝기 키가 눌렸을 때 부른다. 그 키는 macOS가 내장 화면에 직접 적용하므로,
    /// 여기서 또 바꾸면 두 번 어두워진다. 대신 macOS가 바꾼 값을 읽어 나머지 화면을 거기에 맞춘다.
    /// macOS가 직접 바꾸는 화면이 없으면 false를 돌려주고 아무것도 하지 않는다.
    public func followSystem() -> Bool {
        guard let leader = items.first(where: { leaders.contains($0.id) })?.display else { return false }
        followsUntil = Date().addingTimeInterval(followDuration)
        guard following == nil else { return true }
        following = Task { [weak self] in
            while let self, Date() < self.followsUntil {
                try? await Task.sleep(for: self.followInterval)
                if let value = try? await self.client.brightness(of: leader) { self.adopt(value, from: leader.id) }
            }
            self?.following = nil
        }
        return true
    }

    private func adopt(_ value: Double, from leader: String) {
        guard let index = items.firstIndex(where: { $0.id == leader }),
              beforeSignals[leader] ?? items[index].value != value else { return }
        beforeSignals[leader] = nil
        items[index].value = value
        set(value, for: Set(items.map(\.id)).subtracting(leaders))
    }

    private func systemChanged() {
        signals += 1
        catchUp()
    }

    /// 자동 밝기나 제어 센터처럼 밖에서 바뀐 밝기를 보여 주기만 한다. 나머지 화면은 건드리지 않는다.
    private func catchUp() {
        guard catchingUp == nil else { return }
        catchingUp = Task { [weak self] in
            var seen: Int?
            while let self, seen != self.signals {
                seen = self.signals
                for id in self.leaders { await self.showSystemValue(of: id) }
                try? await Task.sleep(for: self.signalInterval)
            }
            self?.catchingUp = nil
        }
    }

    private func showSystemValue(of id: String) async {
        while let display = items.first(where: { $0.id == id })?.display {
            // 이 앱이 바꾼 것도 신호로 돌아온다. 다 쓰고 자리 잡기 전의 값으로 되돌아가지 않게 기다린다.
            let write = writes[id]
            let wait = (write?.last ?? .distantPast).addingTimeInterval(settleDuration).timeIntervalSinceNow
            if writing.contains(id) || wait > 0 {
                try? await Task.sleep(for: .seconds(max(wait, 0.05)))
                continue
            }
            guard let value = try? await client.systemBrightness(of: display) else { return }
            // 읽는 사이에 이 앱이 또 바꿨으면 버리고 다시 읽는다.
            guard !writing.contains(id), writes[id]?.count == write?.count else { continue }
            // 이 앱이 쓴 값을 macOS가 Float로 돌려주며 생기는 차이는 바뀐 것이 아니다.
            if let index = items.firstIndex(where: { $0.id == id }), abs(items[index].value - value) > 0.00001 {
                beforeSignals[id] = beforeSignals[id] ?? items[index].value
                items[index].value = value
            }
            return
        }
    }

    /// 슬라이더를 끄는 동안 쌓인 중간값은 버리고 항상 마지막 값만 보낸다.
    private func flush(_ display: Display) async {
        while let value = pending.removeValue(forKey: display.id) {
            do {
                try await client.setBrightness(value, of: display)
                failures[display.id] = nil
            } catch {
                failures[display.id] = error.localizedDescription
                // 적용되지 않은 값을 적용된 것처럼 보여주지 않도록 실제 값을 다시 읽는다.
                if let actual = try? await client.brightness(of: display), pending[display.id] == nil,
                   let index = items.firstIndex(where: { $0.id == display.id }) {
                    items[index].value = actual
                }
            }
        }
        writing.remove(display.id)
        writes[display.id] = ((writes[display.id]?.count ?? 0) + 1, Date())
        // 한 대의 성공이 다른 모니터의 실패를 가리지 않도록 모니터별로 모아서 보여준다.
        let message = failures.min { $0.key < $1.key }?.value
        if errorMessage != message { errorMessage = message }
    }
}
