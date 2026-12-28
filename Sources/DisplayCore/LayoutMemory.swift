import Foundation

/// 연결된 화면 조합마다 따로 기억하는 배치. MacBook만 쓸 때와 iPad를 붙였을 때처럼
/// 조합이 다르면 서로 덮어쓰지 않는다.
struct LayoutMemory: Equatable, Codable {
    /// 조합의 이름(화면 UUID를 정렬해 이은 것)별 배치.
    private var layouts: [String: [String: Placement]] = [:]

    init() {}

    /// 조합을 구분하지 않던 예전 버전이 저장한 배치 하나를 이어받는다.
    init(carryingOver layout: [String: Placement]?) {
        if let layout { remember(layout) }
    }

    func layout(for displays: some Sequence<String>) -> [String: Placement]? { layouts[Self.name(displays)] }

    mutating func remember(_ layout: [String: Placement]) {
        guard !layout.isEmpty else { return }
        layouts[Self.name(layout.keys)] = layout
    }

    private static func name(_ displays: some Sequence<String>) -> String { displays.sorted().joined(separator: "+") }
}
