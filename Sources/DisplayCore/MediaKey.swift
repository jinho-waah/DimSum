/// 키보드의 밝기·음량 키.
public enum MediaKey: Int, Sendable {
    case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7

    /// 시스템 이벤트의 data1 값에서 어떤 키가 눌렸는지 꺼낸다.
    public static func decode(_ data: Int) -> (key: MediaKey, isDown: Bool)? {
        MediaKey(rawValue: (data & 0xFFFF_0000) >> 16).map { ($0, (data & 0xFF00) >> 8 == 0x0A) }
    }
}
