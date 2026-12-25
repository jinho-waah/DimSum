import CoreGraphics
import Foundation
import IOKit

/// 모니터 자체가 가진 조절 항목. 값은 표준(MCCS)에 정해진 번호다.
public enum HardwareControl: UInt8, CaseIterable, Sendable {
    case brightness = 0x10, contrast = 0x12, colorPreset = 0x14
    case red = 0x16, green = 0x18, blue = 0x1A
    case input = 0x60, volume = 0x62, mute = 0x8D
}

public struct HardwareValue: Equatable, Sendable {
    public let current: UInt16
    public let maximum: UInt16
}

public enum MonitorInput {
    public static func name(_ code: UInt8) -> String {
        switch code {
        case 0x01, 0x02: "VGA \(code)"
        case 0x03, 0x04: "DVI \(code - 2)"
        case 0x0F, 0x10: "DisplayPort \(code - 0x0E)"
        case 0x11, 0x12: "HDMI \(code - 0x10)"
        case 0x1B: "USB-C"
        default: String(format: "입력 0x%02X", code)
        }
    }

    /// 모니터가 보낸 기능 목록에서 `60(0F 11 12)` 부분의 입력 번호를 꺼낸다.
    static func parse(capabilities: String) -> [UInt8] {
        guard let match = capabilities.firstMatch(of: #/vcp\(.*?[\s(]60\s?\(([0-9A-Fa-f\s]*)\)/#) else { return [] }
        return match.1.split(separator: " ").compactMap { UInt8($0, radix: 16) }
    }
}

/// 모니터와 통신하는 공개 표준(VESA DDC/CI)의 메시지 형식.
enum DDCMessage {
    static let chipAddress: UInt32 = 0x37
    static let hostAddress: UInt32 = 0x51
    static let replyLength = 11

    static func read(_ code: UInt8) -> [UInt8] { sealed([0x82, 0x01, code]) }

    static func write(_ code: UInt8, _ value: UInt16) -> [UInt8] {
        sealed([0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    static func capabilities(offset: Int) -> [UInt8] {
        sealed([0x83, 0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)])
    }

    /// 기능 목록의 한 조각. 끝에 도달하면 빈 배열, 응답이 깨졌으면 nil.
    static func parseCapabilities(_ reply: [UInt8], offset: Int) -> [UInt8]? {
        let length = Int(reply[1] & 0x7F)
        guard reply[2] == 0xE3, length >= 3, length + 2 < reply.count,
              Int(reply[3]) << 8 | Int(reply[4]) == offset,
              reply[0..<(length + 2)].reduce(0x50, ^) == reply[length + 2]
        else { return nil }
        return Array(reply[5..<(length + 2)].prefix { $0 != 0 })
    }

    /// 체크섬이 맞고, 요청한 항목에 대한 정상 응답일 때만 값을 돌려준다.
    static func parse(_ reply: [UInt8], for code: UInt8) -> HardwareValue? {
        guard reply.count == replyLength, reply[0..<10].reduce(0x50, ^) == reply[10],
              reply[2] == 0x02, reply[3] == 0, reply[4] == code
        else { return nil }
        let maximum = UInt16(reply[6]) << 8 | UInt16(reply[7])
        let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
        return maximum > 0 ? HardwareValue(current: current, maximum: maximum) : nil
    }

    private static func sealed(_ body: [UInt8]) -> [UInt8] {
        body + [body.reduce(0x6E ^ UInt8(hostAddress), ^)]
    }
}

/// Apple Silicon에서 외부 모니터와 직접 통신하는 통로. 공개 헤더가 없는 시스템 함수를 쓴다.
struct MonitorPort {
    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias Transfer = @convention(c) (
        CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias CopyEDID = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn
    private typealias OverrideEDID = @convention(c) (CFTypeRef, UInt32, CFData?) -> IOReturn
    private typealias Info = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    private static let create: Create? = PrivateSymbol.find("IOAVServiceCreateWithService")
    private static let readI2C: Transfer? = PrivateSymbol.find("IOAVServiceReadI2C")
    private static let writeI2C: Transfer? = PrivateSymbol.find("IOAVServiceWriteI2C")
    private static let copyEDID: CopyEDID? = PrivateSymbol.find("IOAVServiceCopyEDID")
    private static let setVirtualEDID: OverrideEDID? = PrivateSymbol.find("IOAVServiceSetVirtualEDIDMode")
    private static let displayInfo: Info? = PrivateSymbol.find("CoreDisplay_DisplayCreateInfoDictionary")

    private let service: CFTypeRef

    /// 모델이 같은 모니터도 섞이지 않도록 이름이 아니라 물리적인 출력 단자(dispextN)로 짝을 맞춘다.
    static func output(of displayID: CGDirectDisplayID) -> String? {
        let info = displayInfo?(displayID)?.takeRetainedValue() as? [String: Any]
        let location = info?["IODisplayLocation"] as? String
        return location?.split(separator: "/").first { $0.hasPrefix("dispext") }?
            .split(separator: "@").first.map(String.init)
    }

    init?(displayID: CGDirectDisplayID) {
        guard let output = Self.output(of: displayID) else { return nil }
        self.init(output: output)
    }

    init?(output: String) {
        guard let create = Self.create else { return nil }

        var iterator: io_iterator_t = 0
        guard IORegistryCreateIterator(
            kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
            &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        // 통로를 열면 시스템 목록이 바뀌어 순회가 끊기므로, 찾은 뒤 순회를 마치고 연다.
        var match: io_service_t = 0
        while match == 0, case let entry = IOIteratorNext(iterator), entry != 0 {
            if IOObjectConformsTo(entry, "DCPAVServiceProxy") != 0,
               let path = IORegistryEntryCopyPath(entry, kIOServicePlane)?.takeRetainedValue() as String?,
               path.contains("/\(output):") {
                match = entry
            } else {
                IOObjectRelease(entry)
            }
        }
        guard match != 0 else { return nil }
        defer { IOObjectRelease(match) }
        guard let service = create(nil, match)?.takeRetainedValue() else { return nil }
        self.service = service
    }

    func edid() -> EDID? {
        var data: Unmanaged<CFData>?
        guard let copyEDID = Self.copyEDID, copyEDID(service, &data) == KERN_SUCCESS,
              let bytes = data?.takeRetainedValue() as Data?
        else { return nil }
        return EDID(Array(bytes))
    }

    /// Mac이 모니터의 사양표 대신 읽을 내용을 정한다. nil이면 모니터의 것을 그대로 쓴다.
    func overrideEDID(_ edid: EDID?) -> Bool {
        guard let setVirtualEDID = Self.setVirtualEDID else { return false }
        return setVirtualEDID(service, edid == nil ? 0 : 1, edid.map { Data($0.bytes) as CFData }) == KERN_SUCCESS
    }

    /// 기능 목록 전체. 여러 번 나눠 받아야 해서 몇 초가 걸린다.
    func capabilities() -> String? {
        var text: [UInt8] = []
        while text.count < 4096 {
            var chunk: [UInt8]?
            for _ in 0..<4 where chunk == nil {
                var request = DDCMessage.capabilities(offset: text.count)
                var reply = [UInt8](repeating: 0, count: 39)
                if transfer(Self.writeI2C, &request) {
                    usleep(60_000)
                    if transfer(Self.readI2C, &reply) {
                        chunk = DDCMessage.parseCapabilities(reply, offset: text.count)
                    }
                }
                usleep(40_000)
            }
            guard let chunk else { return nil }
            if chunk.isEmpty { break }
            text += chunk
        }
        return String(decoding: text, as: UTF8.self)
    }

    func read(_ code: UInt8) -> HardwareValue? {
        for _ in 0..<3 {
            var request = DDCMessage.read(code)
            var reply = [UInt8](repeating: 0, count: DDCMessage.replyLength)
            if transfer(Self.writeI2C, &request) {
                usleep(50_000)
                if transfer(Self.readI2C, &reply), let value = DDCMessage.parse(reply, for: code) {
                    return value
                }
            }
            usleep(40_000)
        }
        return nil
    }

    func write(_ code: UInt8, _ value: UInt16) -> Bool {
        var message = DDCMessage.write(code, value)
        let sent = transfer(Self.writeI2C, &message)
        // 표준은 쓰기 뒤에 50ms를 기다리도록 정한다. 너무 빨리 이어 보내면 모니터가 놓칠 수 있다.
        usleep(50_000)
        return sent
    }

    private func transfer(_ function: Transfer?, _ bytes: inout [UInt8]) -> Bool {
        guard let function else { return false }
        return function(
            service, DDCMessage.chipAddress, DDCMessage.hostAddress, &bytes, UInt32(bytes.count)) == KERN_SUCCESS
    }
}
