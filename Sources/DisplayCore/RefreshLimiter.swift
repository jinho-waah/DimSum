import CoreGraphics
import Foundation
import IOKit

/// 이 모니터가 쓰는 디스플레이 파이프 수와, 요청할 수 있는 최대 수.
public struct DisplayPipes: Equatable, Sendable {
    public let used: Int
    public let maximum: Int
}

/// 모니터가 Mac에 알리는 최대 주사율을 낮춘다. 모니터에는 아무것도 쓰지 않고 Mac이 읽는 사양표만 바꾼다.
///
/// 4K 144Hz 이상을 지원한다고 알리는 모니터는 디스플레이 파이프를 2개까지 요청해 다른 모니터 몫을 줄일 수 있다.
enum RefreshLimiter {
    struct Info: Sendable {
        /// 원래 사양표에 적힌 최대 주사율.
        let maximumRefresh: Int?
        let pipes: DisplayPipes?
    }

    static func info(of display: Display) -> Info {
        guard let output = MonitorPort.output(of: display.displayID) else { return Info(maximumRefresh: nil, pipes: nil) }
        let edid = MonitorPort(output: output).flatMap { original(for: display.id, port: $0) }
        return Info(maximumRefresh: edid?.maximumRefresh, pipes: pipes(of: output))
    }

    /// nil이면 모니터의 원래 사양표로 되돌린다.
    static func apply(_ limit: Int?, output: String, displayID id: String) throws {
        guard let port = MonitorPort(output: output) else {
            throw DisplayError(errorDescription: "모니터와 통신할 수 없습니다.")
        }
        var replacement: EDID?
        if let limit {
            guard let original = original(for: id, port: port), let limited = original.limited(to: limit) else {
                throw DisplayError(errorDescription: "이 모니터의 사양표는 안전하게 바꿀 수 없습니다.")
            }
            replacement = limited
        }
        guard port.overrideEDID(replacement) else {
            throw DisplayError(errorDescription: "macOS가 사양표 변경을 거부했습니다.")
        }
    }

    /// 비상 복구용. 화면이 사라져 모니터를 알아볼 수 없어도 출력 단자 이름만으로 되돌린다.
    @discardableResult
    static func reset(output: String) -> Bool { MonitorPort(output: output)?.overrideEDID(nil) ?? false }

    /// 이미 상한을 건 뒤에는 고친 사양표가 읽힐 수 있으므로, 처음 본 원본을 저장해 두고 쓴다.
    private static func original(for id: String, port: MonitorPort) -> EDID? {
        let key = "edid.\(id)"
        let saved = UserDefaults.standard.data(forKey: key).flatMap { EDID(Array($0)) }
        guard let current = port.edid() else { return saved }
        if let saved, saved.bytes[8..<18] == current.bytes[8..<18], saved.maximumRefresh >= current.maximumRefresh {
            return saved
        }
        UserDefaults.standard.set(Data(current.bytes), forKey: key)
        return current
    }

    private static func pipes(of output: String) -> DisplayPipes? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleDisplayConnectionManager"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let mapping = IORegistryEntryCreateCFProperty(service, "ConnectionMapping" as CFString, nil, 0)?
            .takeRetainedValue() as? [[String: Any]]
        // 화면 출력 dispextN은 이 목록에서 DCPEXTN이라는 이름을 쓴다.
        let role = output.uppercased().replacingOccurrences(of: "DISPEXT", with: "DCPEXT")
        guard let entry = mapping?.first(where: { $0["role"] as? String == role }),
              let used = entry["PipeIDs"] as? [Int], let maximum = entry["MaxPipes"] as? Int
        else { return nil }
        return DisplayPipes(used: used.count, maximum: maximum)
    }
}
