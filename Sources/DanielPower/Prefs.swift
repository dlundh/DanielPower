import Foundation
import Combine

enum MagSafeMode: String, CaseIterable, Identifiable, Codable {
    case system, chargeState, green, orange, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "macOS default"
        case .chargeState: return "Show charge state"
        case .green: return "Always green"
        case .orange: return "Always orange"
        case .off: return "Always off"
        }
    }
}

enum AutoCalibration: String, CaseIterable, Identifiable, Codable {
    case off, biweekly, monthly
    var id: String { rawValue }
    var days: Int? { self == .biweekly ? 14 : self == .monthly ? 30 : nil }
    var label: String { self == .off ? "Off" : self == .biweekly ? "Every 2 weeks" : "Every month" }
}

/// All user settings, persisted to UserDefaults.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private static let d = UserDefaults.standard
    private static func v<T>(_ key: String, _ def: T) -> T { d.object(forKey: key) as? T ?? def }

    // General
    @Published var enabled: Bool = Prefs.v("enabled", true) { didSet { Self.d.set(enabled, forKey: "enabled") } }
    @Published var showPercentInMenuBar: Bool = Prefs.v("showPercentInMenuBar", true) { didSet { Self.d.set(showPercentInMenuBar, forKey: "showPercentInMenuBar") } }
    @Published var useHardwarePercentage: Bool = Prefs.v("useHardwarePercentage", false) { didSet { Self.d.set(useHardwarePercentage, forKey: "useHardwarePercentage") } }
    @Published var restoreOnQuit: Bool = Prefs.v("restoreOnQuit", false) { didSet { Self.d.set(restoreOnQuit, forKey: "restoreOnQuit") } }
    @Published var notifications: Bool = Prefs.v("notifications", true) { didSet { Self.d.set(notifications, forKey: "notifications") } }

    // Charging
    @Published var chargeLimit: Int = Prefs.v("chargeLimit", 80) { didSet { Self.d.set(chargeLimit, forKey: "chargeLimit") } }
    @Published var allowBelow80: Bool = Prefs.v("allowBelow80", false) { didSet { Self.d.set(allowBelow80, forKey: "allowBelow80") } }
    @Published var sailingEnabled: Bool = Prefs.v("sailingEnabled", false) { didSet { Self.d.set(sailingEnabled, forKey: "sailingEnabled") } }
    @Published var sailingLevel: Int = Prefs.v("sailingLevel", 5) { didSet { Self.d.set(sailingLevel, forKey: "sailingLevel") } }
    @Published var heatProtectEnabled: Bool = Prefs.v("heatProtectEnabled", false) { didSet { Self.d.set(heatProtectEnabled, forKey: "heatProtectEnabled") } }
    @Published var heatMaxTemp: Double = Prefs.v("heatMaxTemp", 35.0) { didSet { Self.d.set(heatMaxTemp, forKey: "heatMaxTemp") } }
    @Published var automaticDischarge: Bool = Prefs.v("automaticDischarge", false) { didSet { Self.d.set(automaticDischarge, forKey: "automaticDischarge") } }
    @Published var dischargeTo: Int = Prefs.v("dischargeTo", 50) { didSet { Self.d.set(dischargeTo, forKey: "dischargeTo") } }

    // Sleep
    @Published var stopChargingWhenSleeping: Bool = Prefs.v("stopChargingWhenSleeping", false) { didSet { Self.d.set(stopChargingWhenSleeping, forKey: "stopChargingWhenSleeping") } }
    @Published var disableSleepUntilLimit: Bool = Prefs.v("disableSleepUntilLimit", true) { didSet { Self.d.set(disableSleepUntilLimit, forKey: "disableSleepUntilLimit") } }
    @Published var disableSleepWhileDischarging: Bool = Prefs.v("disableSleepWhileDischarging", true) { didSet { Self.d.set(disableSleepWhileDischarging, forKey: "disableSleepWhileDischarging") } }

    // MagSafe
    @Published var magsafeMode: MagSafeMode = MagSafeMode(rawValue: Prefs.v("magsafeMode", "system")) ?? .system { didSet { Self.d.set(magsafeMode.rawValue, forKey: "magsafeMode") } }
    @Published var magsafeBlinkDischarge: Bool = Prefs.v("magsafeBlinkDischarge", true) { didSet { Self.d.set(magsafeBlinkDischarge, forKey: "magsafeBlinkDischarge") } }

    // Calibration
    @Published var autoCalibration: AutoCalibration = AutoCalibration(rawValue: Prefs.v("autoCalibration", "off")) ?? .off { didSet { Self.d.set(autoCalibration.rawValue, forKey: "autoCalibration") } }
    @Published var lastCalibrationDate: Date? = Prefs.d.object(forKey: "lastCalibrationDate") as? Date { didSet { Self.d.set(lastCalibrationDate, forKey: "lastCalibrationDate") } }

    // Schedule
    @Published var schedule: [ScheduleItem] = {
        guard let data = Prefs.d.data(forKey: "schedule") else { return [] }
        return (try? JSONDecoder().decode([ScheduleItem].self, from: data)) ?? []
    }() {
        didSet { Self.d.set(try? JSONEncoder().encode(schedule), forKey: "schedule") }
    }

    var minimumLimit: Int { allowBelow80 ? 20 : 50 }

    /// Limit actually enforced (clamped to the allowed range).
    var effectiveLimit: Int { min(100, max(minimumLimit, chargeLimit)) }
}
