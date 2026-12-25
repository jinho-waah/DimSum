import ColorSync
import CoreGraphics
import Foundation

public struct ColorProfile: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public var id: URL { url }
}

/// 모니터별 색상 프로필(ICC)을 읽고 바꾼다.
public enum ColorProfiles {
    public static func installed() -> [ColorProfile] {
        final class Box { var profiles: [ColorProfile] = [] }
        let box = Box()
        var seed: UInt32 = 0
        ColorSyncIterateInstalledProfiles({ info, context in
            guard let info = info as? [String: Any], let context,
                  let url = info[kColorSyncProfileURL.takeUnretainedValue() as String] as? URL,
                  let name = info[kColorSyncProfileDescription.takeUnretainedValue() as String] as? String,
                  info[kColorSyncProfileClass.takeUnretainedValue() as String] as? String
                    == kColorSyncSigDisplayClass.takeUnretainedValue() as String
            else { return true }
            Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().profiles.append(ColorProfile(url: url, name: name))
            return true
        }, &seed, Unmanaged.passUnretained(box).toOpaque(), nil)
        return box.profiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 사용자가 따로 지정한 프로필. 기본 프로필을 쓰고 있으면 nil.
    public static func custom(for display: CGDirectDisplayID) -> URL? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let info = ColorSyncDeviceCopyDeviceInfo(deviceClass, uuid)?.takeRetainedValue() as? [String: Any],
              let profiles = info[kColorSyncCustomProfiles.takeUnretainedValue() as String] as? [String: Any]
        else { return nil }
        return profiles.values.compactMap { $0 as? URL }.first
    }

    /// nil이면 기본 프로필로 되돌린다.
    public static func set(_ url: URL?, for display: CGDirectDisplayID) throws {
        let profile: Any = url ?? kCFNull as Any
        let settings: [String: Any] = [
            kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String: profile,
            kColorSyncProfileUserScope.takeUnretainedValue() as String: kCFPreferencesCurrentUser,
        ]
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              ColorSyncDeviceSetCustomProfiles(deviceClass, uuid, settings as CFDictionary)
        else { throw DisplayError(errorDescription: "색상 프로필을 바꾸지 못했습니다.") }
    }

    private static var deviceClass: CFString { kColorSyncDisplayDeviceClass.takeUnretainedValue() }
}
