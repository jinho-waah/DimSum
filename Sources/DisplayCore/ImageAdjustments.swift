import Foundation

/// 감마 테이블로 만드는 색상 조정. 모든 값은 0이 원래 상태다.
public struct ImageAdjustments: Equatable, Codable, Sendable {
    /// 양수면 따뜻하게(노랗게), 음수면 차갑게(파랗게). -1...1
    public var temperature = 0.0
    /// 양수면 중간 밝기를 밝게, 음수면 어둡게. -1...1
    public var gamma = 0.0
    /// -0.5...0.5
    public var contrast = 0.0
    public var inverted = false

    public init() {}

    public var isNeutral: Bool { self == ImageAdjustments() }

    /// 원본 테이블(빨강, 초록, 파랑)에 조정과 어둡기를 합친 새 테이블을 만든다.
    func table(from base: [[Float]], dim: Double) -> [[Float]] {
        let warm = max(temperature, 0), cool = max(-temperature, 0)
        let gains = [1 - 0.45 * cool, 1 - 0.25 * warm - 0.12 * cool, 1 - 0.7 * warm]
        let exponent = pow(2, -gamma)
        return zip(base, gains).map { channel, gain in
            guard channel.count > 1 else { return channel }
            let last = Double(channel.count - 1)
            return channel.indices.map { index in
                var level = (Double(index) / last - 0.5) * (1 + contrast) + 0.5
                level = pow(min(max(level, 0), 1), exponent)
                if inverted { level = 1 - level }
                let position = level * last
                let low = Int(position), high = min(low + 1, channel.count - 1)
                let fraction = position - Double(low)
                let sample = Double(channel[low]) * (1 - fraction) + Double(channel[high]) * fraction
                return Float(sample * gain * dim)
            }
        }
    }
}
