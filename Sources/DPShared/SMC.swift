import Foundation
import SMCKit

/// Swift wrappers around the C SMC bridge. Reads work unprivileged; writes need root (helper only).
public enum SMC {
    @discardableResult
    public static func open() -> Bool { dp_smc_open() == 0 }

    public static func exists(_ key: String) -> Bool {
        var info = DPSMCKeyInfo()
        return dp_smc_key_info(key, &info) == 0
    }

    public static func size(of key: String) -> Int? {
        var info = DPSMCKeyInfo()
        return dp_smc_key_info(key, &info) == 0 ? Int(info.size) : nil
    }

    public static func read(_ key: String) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: 32)
        var len: UInt32 = 0
        var type: UInt32 = 0
        let r = dp_smc_read(key, &buf, &len, &type)
        return r == 0 ? Array(buf.prefix(Int(len))) : nil
    }

    /// Every key name the SMC exposes.
    public static func allKeys() -> [String] {
        let n = dp_smc_key_count()
        guard n > 0 else { return [] }
        var keys: [String] = []
        keys.reserveCapacity(Int(n))
        var buf = [CChar](repeating: 0, count: 5)
        for i in 0..<UInt32(n) where dp_smc_key_at(i, &buf) == 0 {
            keys.append(String(cString: buf))
        }
        return keys
    }

    @discardableResult
    public static func write(_ key: String, _ bytes: [UInt8]) -> Int32 {
        Int32(dp_smc_write(key, bytes, UInt32(bytes.count)))
    }
}

/// SMC keys used for charge control. Which ones exist depends on the Mac and firmware,
/// so everything is probed at runtime.
public enum SMCKey {
    // Charging inhibit
    public static let chte = "CHTE"   // Apple Silicon, macOS 15+ firmware. ui32: 1 = inhibit, 0 = allow
    public static let ch0b = "CH0B"   // Apple Silicon (older firmware) & Intel. ui8: 0x02 = inhibit, 0x00 = allow
    public static let ch0c = "CH0C"
    public static let chlt = "CHLT"   // macOS 26+ firmware charge limit [limit%, hyst, hyst], normally set by powerd (MCL)
    // Adapter disable (force discharge while plugged in)
    public static let chie = "CHIE"   // Apple Silicon, newer firmware. 0x08 = adapter off
    public static let ch0j = "CH0J"   // Apple Silicon, older firmware. 0x20 = adapter off
    public static let ch0i = "CH0I"   // Intel. 0x01 = adapter off
    // Misc
    public static let aclc = "ACLC"   // MagSafe LED. 0 system, 1 off, 3 green, 4 orange
    public static let bclm = "BCLM"   // Intel hardware charge limit (percent)
    public static let chwa = "CHWA"   // Apple Silicon fixed 80% limit (older firmware)

    /// Keys the helper is allowed to write. Anything else is rejected.
    public static let writable: Set<String> = [chte, ch0b, ch0c, chlt, chie, ch0j, ch0i, aclc, bclm, chwa]
}

public enum MagSafeLED: UInt8, CaseIterable {
    case system = 0x00
    case off = 0x01
    case green = 0x03
    case orange = 0x04
}

/// Byte patterns for each control method, so app and helper agree.
public enum SMCValues {
    public static func chte(inhibit: Bool) -> [UInt8] { inhibit ? [0x01, 0x00, 0x00, 0x00] : [0, 0, 0, 0] }
    public static func ch0bc(inhibit: Bool) -> [UInt8] { [inhibit ? 0x02 : 0x00] }
    public static func chie(adapterOff: Bool) -> [UInt8] { [adapterOff ? 0x08 : 0x00] }
    public static func ch0j(adapterOff: Bool) -> [UInt8] { [adapterOff ? 0x20 : 0x00] }
    public static func ch0i(adapterOff: Bool) -> [UInt8] { [adapterOff ? 0x01 : 0x00] }
}
