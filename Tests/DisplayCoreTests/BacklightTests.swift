import os
import XCTest
@testable import DisplayCore

final class BacklightTests: XCTestCase {
    /// 알림이 올 때마다 저장해 둔 함수가 한 겹씩 더 감싸이면, 다시 등록하며 한꺼번에 풀릴 때 스택이 넘쳐 앱이 꺼진다.
    /// 화면에는 등록하지 않고 알림이 온 뒤의 길만 지나므로, 실제 밝기는 건드리지 않고 내장 화면이 없는 Mac에서도 된다.
    func testWatchingAgainAfterAMillionSignalsDoesNotOverflowTheStack() async {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        // 100만 번은 초마다 60번씩 네 시간 넘게 바뀌는 횟수다.
        for count in [20_000, 1_000_000] {
            calls.withLock { $0 = 0 }
            // 앱에서처럼 스택이 작은 스레드에서 다시 등록한다.
            await Task.detached {
                _ = Backlight.remember(1) { calls.withLock { $0 += 1 } }
                for _ in 0..<count { Backlight.signal() }
                XCTAssertEqual(Backlight.remember(1) {}, 1)
            }.value
            XCTAssertEqual(calls.withLock { $0 }, count, "알림마다 빠짐없이 불러야 한다")
        }
    }
}
