import Foundation
import DPShared

/// Detects how this Mac can be controlled and applies the controller's decision.
///
/// Charge control methods, best first:
///  - `.mcl`   macOS 26+ Manual Charge Limit via PowerUI (80…100), falling back to a direct
///             `CHLT` SMC write for holds below 80 %. Firmware-enforced, survives sleep.
///  - `.chte`  `CHTE` charge inhibit (Apple Silicon, macOS 15 era firmware)
///  - `.ch0bc` `CH0B`/`CH0C` charge inhibit (older Apple Silicon firmware, Intel)
///
/// Reads are direct (unprivileged); SMC writes go through the helper, and only when the
/// read-back differs from the desired value.
final class ChargingBackend {
    enum ChargeMethod: String { case mcl = "PowerUI MCL (+CHLT)", chte = "CHTE", ch0bc = "CH0B/CH0C", none = "none" }
    enum AdapterMethod: String { case chie = "CHIE", ch0j = "CH0J", ch0i = "CH0I", none = "none" }

    let helper: HelperClient
    private(set) var chargeMethod: ChargeMethod = .none
    private(set) var adapterMethod: AdapterMethod = .none
    private(set) var hasMagSafeLED = false
    private(set) var hasCHLT = false
    private var powerUI: PowerUIClient?

    init(helper: HelperClient) {
        self.helper = helper
        detect()
    }

    func detect() {
        SMC.open()
        hasCHLT = SMC.exists(SMCKey.chlt)
        powerUI = PowerUIClient()

        if powerUI != nil { chargeMethod = .mcl }
        else if SMC.exists(SMCKey.chte) { chargeMethod = .chte }
        else if SMC.exists(SMCKey.ch0b) && SMC.exists(SMCKey.ch0c) { chargeMethod = .ch0bc }
        else { chargeMethod = .none }

        if SMC.exists(SMCKey.chie) { adapterMethod = .chie }
        else if SMC.exists(SMCKey.ch0j) { adapterMethod = .ch0j }
        else if SMC.exists(SMCKey.ch0i) { adapterMethod = .ch0i }
        else { adapterMethod = .none }

        hasMagSafeLED = SMC.exists(SMCKey.aclc)
    }

    var supportsDischarge: Bool { adapterMethod != .none }

    /// With MCL the firmware stops at the limit by itself, so the Mac may sleep while charging.
    var limitSurvivesSleep: Bool { chargeMethod == .mcl }

    // MARK: Read-back

    var chlt: [UInt8]? { hasCHLT ? SMC.read(SMCKey.chlt) : nil }

    /// The hardware limit currently in force (MCL / CHLT), if this Mac has one.
    var hardwareLimit: Int? { chlt?.first.map(Int.init) ?? powerUI?.limit }

    var chargingInhibited: Bool? {
        switch chargeMethod {
        case .chte: return SMC.read(SMCKey.chte).map { $0.contains { $0 != 0 } }
        case .ch0bc: return SMC.read(SMCKey.ch0b).map { ($0.first ?? 0) != 0 }
        case .mcl, .none: return nil
        }
    }

    var adapterDisabled: Bool? {
        switch adapterMethod {
        case .chie: return SMC.read(SMCKey.chie).map { ($0.first ?? 0) != 0 }
        case .ch0j: return SMC.read(SMCKey.ch0j).map { ($0.first ?? 0) != 0 }
        case .ch0i: return SMC.read(SMCKey.ch0i).map { ($0.first ?? 0) != 0 }
        case .none: return nil
        }
    }

    var currentLED: UInt8? { SMC.read(SMCKey.aclc)?.first }

    // MARK: Apply

    /// - Parameters:
    ///   - charge: whether the battery may charge right now
    ///   - adapter: whether the adapter powers the Mac (false = discharge while plugged)
    ///   - limit: the target the battery should charge up to when `charge` is true
    ///   - percent: current battery percentage (used to "hold" on MCL Macs)
    func apply(charge: Bool, adapter: Bool, limit: Int, percent: Int) async {
        switch chargeMethod {
        case .mcl:
            // Charging: cap at the limit. Holding: cap at the current level (never above the limit).
            let target = charge ? limit : min(limit, max(percent, 5))
            await setHardwareLimit(target)
        case .chte, .ch0bc:
            if chargingInhibited != !charge { await setChargeInhibit(!charge) }
        case .none:
            break
        }
        if supportsDischarge, adapterDisabled != !adapter { await setAdapter(adapter) }
    }

    /// MCL for 80…100; direct CHLT write below that (experimental — powerd may re-assert its own value,
    /// which the controller corrects on the next tick).
    func setHardwareLimit(_ value: Int) async {
        let v = min(100, max(5, value))
        let current = chlt?.first.map(Int.init)
        if current == v || (current == nil && powerUI?.limit == v) { return }
        if PowerUIClient.validRange.contains(v), let p = powerUI, p.limit != v, p.setLimit(v) {
            // powerd mirrors the new MCL value into CHLT.
            return
        }
        // MCL already says v but CHLT disagrees (or v < 80): write CHLT directly.
        guard var bytes = chlt, !bytes.isEmpty else { return }
        bytes[0] = UInt8(v)
        await helper.write(SMCKey.chlt, bytes)
    }

    private func setChargeInhibit(_ inhibit: Bool) async {
        switch chargeMethod {
        case .chte:
            await helper.write(SMCKey.chte, SMCValues.chte(inhibit: inhibit))
        case .ch0bc:
            await helper.write(SMCKey.ch0b, SMCValues.ch0bc(inhibit: inhibit))
            await helper.write(SMCKey.ch0c, SMCValues.ch0bc(inhibit: inhibit))
        case .mcl, .none: break
        }
    }

    func setAdapter(_ on: Bool) async {
        switch adapterMethod {
        case .chie: await helper.write(SMCKey.chie, SMCValues.chie(adapterOff: !on))
        case .ch0j: await helper.write(SMCKey.ch0j, SMCValues.ch0j(adapterOff: !on))
        case .ch0i: await helper.write(SMCKey.ch0i, SMCValues.ch0i(adapterOff: !on))
        case .none: break
        }
    }

    private var lastLED: MagSafeLED?

    func setLED(_ led: MagSafeLED) async {
        guard hasMagSafeLED else { return }
        // In "system" mode the SMC reports the colour macOS chose (e.g. 03 green), not 00,
        // so compare against what we last wrote rather than the read-back.
        if led == .system {
            guard lastLED != .system else { return }
        } else if currentLED == led.rawValue {
            lastLED = led
            return
        }
        if await helper.write(SMCKey.aclc, [led.rawValue]) { lastLED = led }
    }

    /// Stock behaviour: no limit, adapter on.
    func releaseControl() async {
        switch chargeMethod {
        case .mcl: await setHardwareLimit(100)
        case .chte, .ch0bc: await setChargeInhibit(false)
        case .none: break
        }
        if supportsDischarge { await setAdapter(true) }
    }

    /// Called from the will-sleep notification, where we can't await: hold at the current level.
    func holdSync(percent: Int, limit: Int) {
        switch chargeMethod {
        case .mcl:
            let v = min(limit, max(percent, 5))
            if PowerUIClient.validRange.contains(v), powerUI?.setLimit(v) == true { return }
            if var bytes = chlt, !bytes.isEmpty { bytes[0] = UInt8(v); helper.writeSync(SMCKey.chlt, bytes) }
        case .chte: helper.writeSync(SMCKey.chte, SMCValues.chte(inhibit: true))
        case .ch0bc:
            helper.writeSync(SMCKey.ch0b, SMCValues.ch0bc(inhibit: true))
            helper.writeSync(SMCKey.ch0c, SMCValues.ch0bc(inhibit: true))
        case .none: break
        }
    }

    var summary: String {
        var s = "Charging: \(chargeMethod.rawValue) · Adapter: \(adapterMethod.rawValue) · MagSafe LED: \(hasMagSafeLED ? "ACLC" : "no")"
        if let l = hardwareLimit { s += " · HW limit \(l)%" }
        return s
    }
}
