import Foundation

/// 모니터가 지원하는 해상도와 주사율을 적어 Mac에 알리는 사양표.
struct EDID: Equatable {
    struct Timing: Equatable {
        let width: Int
        let height: Int
        let refresh: Double
    }

    private static let blockSize = 128
    private static let descriptors = stride(from: 54, through: 108, by: 18)

    private(set) var bytes: [UInt8]

    /// 머리말과 모든 체크섬이 맞을 때만 만든다.
    init?(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, bytes.count % Self.blockSize == 0,
              bytes.starts(with: [0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00]),
              bytes.count == (Int(bytes[126]) + 1) * Self.blockSize,
              stride(from: 0, to: bytes.count, by: Self.blockSize).allSatisfy({
                  bytes[$0..<($0 + Self.blockSize)].reduce(0, &+) == 0
              })
        else { return nil }
        self.bytes = bytes
    }

    var timings: [Timing] {
        var found = Self.descriptors.compactMap { Self.detailed(bytes, at: $0) }
        for block in extensionBlocks {
            if bytes[block] == 0x02 {
                found += ctaDescriptors(block).compactMap { Self.detailed(bytes, at: $0) }
            } else if bytes[block] == 0x70 {
                for data in displayIDBlocks(block) {
                    found += data.timings.map { Self.displayIDTiming(bytes, at: $0, unit: data.unit) }
                }
            }
        }
        return found
    }

    var maximumRefresh: Int { Int((timings.map(\.refresh).max() ?? 0).rounded()) }

    /// 패널의 실제 픽셀 크기. 화면을 회전해도 바뀌지 않는다.
    var panel: Timing? { timings.max { $0.width * $0.height < $1.width * $1.height } }

    /// 상한보다 높은 주사율을 뺀 사양표. 안전하게 만들 수 없으면 nil.
    ///
    /// 짧은 번호(VIC)로 적힌 모드는 건드리지 않는다. 쓸 만한 해상도 중 120Hz를 넘는 번호가 없어서,
    /// 대신 상한을 120Hz 이상으로만 받는다.
    func limited(to limit: Int) -> EDID? {
        guard (120...255).contains(limit) else { return nil }
        func exceeds(_ timing: Timing?) -> Bool { (timing?.refresh ?? 0) > Double(limit) + 1 }
        var result = self

        for offset in Self.descriptors {
            if exceeds(Self.detailed(bytes, at: offset)) {
                result.bytes.replaceSubrange(offset..<(offset + 18), with: [0, 0, 0, 0x10] + [UInt8](repeating: 0, count: 14))
            } else if Array(bytes[offset..<(offset + 4)]) == [0, 0, 0, 0xFD] {
                // 가변 주사율 범위. 255를 넘는 값은 깃발 비트로 따로 표시한다.
                let maximum = Int(bytes[offset + 6]) + (bytes[offset + 4] & 0b10 != 0 ? 255 : 0)
                if maximum > limit {
                    result.bytes[offset + 6] = UInt8(limit)
                    result.bytes[offset + 4] &= 0b1111_1100
                }
            }
        }
        for block in extensionBlocks {
            if bytes[block] == 0x02 {
                result.limitCTA(block, limit: limit, exceeds: exceeds)
            } else if bytes[block] == 0x70 {
                result.limitDisplayID(block, exceeds: exceeds)
            }
        }
        result.seal()

        // 고친 사양표를 처음부터 다시 읽어, 남은 모드가 원본에 있던 것뿐인지 확인한다.
        let kept = timings.filter { !exceeds($0) }
        guard let checked = EDID(result.bytes), checked.bytes.count == bytes.count, checked.timings == kept,
              let native = timings.map({ $0.width * $0.height }).max(),
              kept.contains(where: { $0.width * $0.height == native && $0.refresh > Double(limit) - 2 })
        else { return nil }
        return checked
    }

    // MARK: 확장 블록

    private var extensionBlocks: StrideTo<Int> { stride(from: Self.blockSize, to: bytes.count, by: Self.blockSize) }

    private func ctaDescriptors(_ block: Int) -> [Int] {
        let start = Int(bytes[block + 2])
        guard start >= 4 else { return [] }
        return stride(from: block + start, through: block + 127 - 18, by: 18).filter { bytes[$0] != 0 || bytes[$0 + 1] != 0 }
    }

    private mutating func limitCTA(_ block: Int, limit: Int, exceeds: (Timing?) -> Bool) {
        let start = Int(bytes[block + 2])
        guard start >= 4 else { return }
        var position = block + 4
        while position < block + start {
            let length = Int(bytes[position] & 0x1F)
            // AMD FreeSync 항목에도 최대 주사율이 적혀 있다.
            if bytes[position] >> 5 == 3, length >= 7, Array(bytes[(position + 1)...(position + 3)]) == [0x1A, 0, 0],
               Int(bytes[position + 7]) > limit {
                bytes[position + 7] = UInt8(limit)
            }
            position += 1 + length
        }
        let kept = ctaDescriptors(block).filter { !exceeds(Self.detailed(bytes, at: $0)) }
            .flatMap { Array(bytes[$0..<($0 + 18)]) }
        let area = (block + start)..<(block + 127)
        bytes.replaceSubrange(area, with: kept + [UInt8](repeating: 0, count: area.count - kept.count))
        // 아래 4비트는 기본(native) 모드의 개수다.
        let native = min(Int(bytes[block + 3] & 0x0F), kept.count / 18)
        bytes[block + 3] = bytes[block + 3] & 0xF0 | UInt8(native)
    }

    private struct DataBlock {
        let start: Int
        let length: Int
        let unit: Double
        let isTiming: Bool
        var timings: StrideTo<Int> { stride(from: start + 3, to: isTiming ? start + 3 + length / 20 * 20 : start + 3, by: 20) }
    }

    private func displayIDBlocks(_ block: Int) -> [DataBlock] {
        var found: [DataBlock] = []
        var position = block + 5
        let end = min(block + 5 + Int(bytes[block + 2]), block + 126)
        while position + 3 <= end, bytes[position] != 0 || bytes[position + 2] != 0 {
            let length = Int(bytes[position + 2])
            guard position + 3 + length <= end else { break }
            // 상세 타이밍은 버전 1에서 0x03(10kHz 단위), 버전 2에서 0x22(1kHz 단위)다.
            found.append(DataBlock(
                start: position, length: length, unit: bytes[position] == 0x03 ? 10_000 : 1_000,
                isTiming: bytes[position] == 0x03 || bytes[position] == 0x22))
            position += 3 + length
        }
        return found
    }

    private mutating func limitDisplayID(_ block: Int, exceeds: (Timing?) -> Bool) {
        var rebuilt: [UInt8] = []
        for data in displayIDBlocks(block) {
            guard data.isTiming else {
                rebuilt += bytes[data.start..<(data.start + 3 + data.length)]
                continue
            }
            var entries = data.timings.filter { !exceeds(Self.displayIDTiming(bytes, at: $0, unit: data.unit)) }
                .map { Array(bytes[$0..<($0 + 20)]) }
            let lostPreferred = data.timings.contains { bytes[$0 + 3] & 0x80 != 0 }
                && !entries.contains { $0[3] & 0x80 != 0 }
            // 권장 모드가 빠졌으면 남은 것 중 첫 번째(가장 높은 주사율)를 권장으로 표시한다.
            if lostPreferred, !entries.isEmpty { entries[0][3] |= 0x80 }
            guard !entries.isEmpty else { continue }
            rebuilt += bytes[data.start..<(data.start + 2)] + [UInt8(entries.count * 20)] + entries.joined()
        }
        let area = (block + 5)..<(block + 5 + Int(bytes[block + 2]))
        guard rebuilt.count <= area.count, area.upperBound < block + 127 else { return }
        bytes.replaceSubrange(area, with: rebuilt + [UInt8](repeating: 0, count: area.count - rebuilt.count))
        let sum = bytes[(block + 1)..<area.upperBound].reduce(0, &+)
        bytes[area.upperBound] = 0 &- sum
    }

    private mutating func seal() {
        for block in stride(from: 0, to: bytes.count, by: Self.blockSize) {
            let sum = bytes[block..<(block + 127)].reduce(0, &+)
            bytes[block + 127] = 0 &- sum
        }
    }

    // MARK: 타이밍 읽기

    private static func detailed(_ b: [UInt8], at o: Int) -> Timing? {
        let clock = Double(Int(b[o]) | Int(b[o + 1]) << 8) * 10_000
        guard clock > 0 else { return nil }
        let width = Int(b[o + 2]) | Int(b[o + 4] >> 4) << 8, blankX = Int(b[o + 3]) | Int(b[o + 4] & 15) << 8
        let height = Int(b[o + 5]) | Int(b[o + 7] >> 4) << 8, blankY = Int(b[o + 6]) | Int(b[o + 7] & 15) << 8
        guard width > 0, height > 0 else { return nil }
        return Timing(width: width, height: height, refresh: clock / Double((width + blankX) * (height + blankY)))
    }

    private static func displayIDTiming(_ b: [UInt8], at o: Int, unit: Double) -> Timing {
        func word(_ i: Int) -> Int { (Int(b[o + i]) | Int(b[o + i + 1]) << 8) + 1 }
        let clock = Double((Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16) + 1) * unit
        return Timing(
            width: word(4), height: word(12), refresh: clock / Double((word(4) + word(6)) * (word(12) + word(14))))
    }
}
