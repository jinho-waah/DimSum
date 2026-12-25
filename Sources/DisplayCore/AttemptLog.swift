import Foundation

/// 상한이 걸리지 않거나 연결이 불안정한 모니터에서 화면이 계속 깜빡이지 않도록 시도 횟수를 제한한다.
/// 10분 안에 실패는 두 번, 성공까지 합쳐 여섯 번까지만 허용한다.
struct AttemptLog {
    private var entries: [(date: Date, worked: Bool)] = []

    mutating func begin(at now: Date = Date()) -> Bool {
        entries.removeAll { now.timeIntervalSince($0.date) > 600 }
        guard entries.count < 6, entries.filter({ !$0.worked }).count < 2 else { return false }
        entries.append((now, false))
        return true
    }

    mutating func succeed() {
        if !entries.isEmpty { entries[entries.count - 1].worked = true }
    }
}
