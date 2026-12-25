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
    private var pending: [String: Double] = [:]
    private var writing: Set<String> = []
    private var failures: [String: String] = [:]
    private var refreshID = 0

    public init(client: any BrightnessControlling = DisplayController()) {
        self.client = client
    }

    /// 전체 슬라이더에 표시할 값. 모니터마다 다르면 평균을 보여준다.
    public var overall: Double? {
        items.isEmpty ? nil : items.map(\.value).reduce(0, +) / Double(items.count)
    }

    public func refresh() async {
        refreshID += 1
        let id = refreshID
        do {
            var loaded: [Item] = []
            for display in DisplayLayout.leftToRight(
                try await client.displays().filter { !$0.isVirtual }, bounds: CGDisplayBounds) {
                loaded.append(Item(display: display, value: try await client.brightness(of: display)))
            }
            // 읽는 사이에 새로 고침이 또 시작됐거나 사용자가 값을 바꿨다면 옛 값으로 덮어쓰지 않는다.
            guard id == refreshID, writing.isEmpty else { return }
            if items != loaded { items = loaded }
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
        // 한 대의 성공이 다른 모니터의 실패를 가리지 않도록 모니터별로 모아서 보여준다.
        let message = failures.min { $0.key < $1.key }?.value
        if errorMessage != message { errorMessage = message }
    }
}
