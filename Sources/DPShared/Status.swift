import Foundation

/// Snapshot the app writes after each evaluation; `dpctl status` and scripts read it.
public struct DPStatus: Codable {
    public var updated: Date
    public var enabled: Bool
    public var state: String
    public var detail: String
    public var percent: Int
    public var hardwarePercent: Double
    public var chargeLimit: Int
    public var pluggedIn: Bool
    public var charging: Bool
    public var temperatureC: Double
    public var healthPercent: Double
    public var cycleCount: Int
    public var adapterWatts: Double?
    public var systemWatts: Double?
    public var batteryWatts: Double
    public var topUp: Bool
    public var dischargeTarget: Int?
    public var calibrationPhase: String?
    public var sailing: Bool
    public var heatProtect: Bool
    public var lowPowerMode: Bool

    public init(updated: Date, enabled: Bool, state: String, detail: String, percent: Int, hardwarePercent: Double,
                chargeLimit: Int, pluggedIn: Bool, charging: Bool, temperatureC: Double, healthPercent: Double,
                cycleCount: Int, adapterWatts: Double?, systemWatts: Double?, batteryWatts: Double, topUp: Bool,
                dischargeTarget: Int?, calibrationPhase: String?, sailing: Bool, heatProtect: Bool, lowPowerMode: Bool) {
        self.updated = updated; self.enabled = enabled; self.state = state; self.detail = detail
        self.percent = percent; self.hardwarePercent = hardwarePercent; self.chargeLimit = chargeLimit
        self.pluggedIn = pluggedIn; self.charging = charging; self.temperatureC = temperatureC
        self.healthPercent = healthPercent; self.cycleCount = cycleCount; self.adapterWatts = adapterWatts
        self.systemWatts = systemWatts; self.batteryWatts = batteryWatts; self.topUp = topUp
        self.dischargeTarget = dischargeTarget; self.calibrationPhase = calibrationPhase; self.sailing = sailing
        self.heatProtect = heatProtect; self.lowPowerMode = lowPowerMode
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
