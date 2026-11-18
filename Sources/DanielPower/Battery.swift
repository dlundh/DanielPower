import Foundation
import IOKit
import DPShared

/// One reading of AppleSmartBattery from the IORegistry.
struct BatterySnapshot {
    var present = false
    var percent = 0                  // what macOS shows
    var hardwarePercent = 0.0        // raw mAh / raw max mAh
    var isCharging = false
    var externalConnected = false
    var fullyCharged = false
    var temperatureC = 0.0
    var cycleCount = 0
    var designCapacity = 0           // mAh
    var nominalCapacity = 0          // mAh, what macOS reports as "Maximum Capacity"
    var maxCapacity = 0              // mAh (raw full-charge capacity)
    var currentCapacity = 0          // mAh (raw remaining)
    var voltage = 0.0                // V
    var amperage = 0.0               // A, negative when discharging
    var adapterWatts: Double?
    var adapterName: String?
    var systemInWatts: Double?       // power drawn from the adapter
    var systemLoadWatts: Double?     // what the Mac is consuming
    var timeRemainingMinutes: Int?

    var batteryWatts: Double { voltage * amperage }
    /// Matches macOS's "Maximum Capacity" (nominal ÷ design).
    var healthPercent: Double {
        guard designCapacity > 0 else { return 0 }
        let cap = nominalCapacity > 0 ? nominalCapacity : maxCapacity
        return Double(cap) / Double(designCapacity) * 100
    }
}

enum BatteryReader {
    static func read() -> BatterySnapshot? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }

        // macOS 26+ moved most capacity fields into a nested "BatteryData" dictionary.
        let sub = dict["BatteryData"] as? [String: Any] ?? [:]
        func num(_ k: String) -> NSNumber? { (dict[k] as? NSNumber) ?? (sub[k] as? NSNumber) }
        func int(_ k: String) -> Int? { num(k)?.intValue }
        func int64(_ k: String) -> Int64? { num(k)?.int64Value }
        func bool(_ k: String) -> Bool { (dict[k] as? NSNumber)?.boolValue ?? false }

        var b = BatterySnapshot()
        b.present = dict["BatteryInstalled"].map { ($0 as? NSNumber)?.boolValue ?? true } ?? true
        b.isCharging = bool("IsCharging")
        b.externalConnected = bool("ExternalConnected")
        b.fullyCharged = bool("FullyCharged")
        b.cycleCount = int("CycleCount") ?? 0
        b.designCapacity = int("DesignCapacity") ?? 0
        b.nominalCapacity = int("NominalChargeCapacity") ?? 0
        b.maxCapacity = int("AppleRawMaxCapacity") ?? int("FullChargeCapacity") ?? b.nominalCapacity
        b.currentCapacity = int("AppleRawCurrentCapacity") ?? int("RemainingCapacity") ?? 0
        if let t = int("Temperature"), t > 0 {
            b.temperatureC = Double(t) / 100.0
        } else {
            b.temperatureC = smcBatteryTemperature() ?? 0
        }
        b.voltage = Double(int("Voltage") ?? 0) / 1000.0
        // Amperage arrives as an unsigned 64-bit pattern when negative; int64Value restores the sign.
        b.amperage = Double(int64("Amperage") ?? 0) / 1000.0

        // On Apple Silicon CurrentCapacity/MaxCapacity are already percentages.
        let cur = int("CurrentCapacity") ?? 0
        let max = int("MaxCapacity") ?? 100
        b.percent = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
        if b.maxCapacity > 0, b.currentCapacity > 0 {
            b.hardwarePercent = Double(b.currentCapacity) / Double(b.maxCapacity) * 100
        } else {
            b.hardwarePercent = Double(b.percent)
        }

        if let adapter = dict["AdapterDetails"] as? [String: Any] {
            if let w = (adapter["Watts"] as? NSNumber)?.doubleValue, w > 0 { b.adapterWatts = w }
            b.adapterName = adapter["Name"] as? String
        }
        if let t = dict["PowerTelemetryData"] as? [String: Any] {
            if let v = (t["SystemPowerIn"] as? NSNumber)?.doubleValue { b.systemInWatts = v / 1000 }
            if let v = (t["SystemLoad"] as? NSNumber)?.doubleValue { b.systemLoadWatts = v / 1000 }
        }
        if let tr = int("TimeRemaining"), tr > 0, tr < 65535 { b.timeRemainingMinutes = tr }
        return b
    }

    /// Battery temperature from the SMC (macOS 26+ no longer puts it in AppleSmartBattery).
    /// TB0T is a little-endian float on current Apple Silicon, sp78 (signed 8.8, big-endian) on older Macs.
    static func smcBatteryTemperature() -> Double? {
        SMC.open()
        for key in ["TB0T", "TB1T", "TB2T"] {
            guard let bytes = SMC.read(key) else { continue }
            var value: Double?
            if bytes.count == 4 {
                let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
                value = Double(Float(bitPattern: bits))
            } else if bytes.count == 2 {
                value = Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256.0
            }
            if let v = value, v > 0, v < 100 { return v }
        }
        return nil
    }
}
