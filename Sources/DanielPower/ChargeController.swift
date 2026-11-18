import Foundation
import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import DPShared

enum ChargeState: String {
    case starting = "Starting…"
    case disabled = "Charge control off"
    case helperMissing = "Helper not installed"
    case unsupported = "This Mac has no supported charge keys"
    case noBattery = "No battery"
    case onBattery = "On battery"
    case charging = "Charging"
    case limitReached = "Limit reached"
    case sailing = "Sailing"
    case paused = "Charging paused"
    case heatProtect = "Heat protection"
    case discharging = "Discharging"
    case toppingUp = "Topping up"
    case calibrating = "Calibrating"

    var symbol: String {
        switch self {
        case .charging, .toppingUp: return "bolt.fill"
        case .limitReached, .paused: return "pause.circle.fill"
        case .sailing: return "sailboat.fill"
        case .heatProtect: return "thermometer.high"
        case .discharging: return "arrow.down.circle.fill"
        case .calibrating: return "arrow.triangle.2.circlepath"
        case .helperMissing, .unsupported: return "exclamationmark.triangle.fill"
        default: return "battery.75percent"
        }
    }
}

/// AlDente-style 5-step calibration: 100% → hold 1h → 10% → 100% → hold 1h → back to limit.
enum CalibrationPhase: Codable, Equatable {
    case chargeFull
    case holdFull(Date)
    case dischargeLow
    case rechargeFull
    case holdFull2(Date)
    case returnToLimit

    var step: Int {
        switch self {
        case .chargeFull: return 1
        case .holdFull: return 2
        case .dischargeLow: return 3
        case .rechargeFull, .holdFull2: return 4
        case .returnToLimit: return 5
        }
    }
}

@MainActor
final class ChargeController: ObservableObject {
    static let shared = ChargeController()

    let prefs = Prefs.shared
    let helper = HelperClient()
    lazy var backend = ChargingBackend(helper: helper)
    let history = History()
    private let scheduler = Scheduler()

    @Published private(set) var battery: BatterySnapshot?
    @Published private(set) var state: ChargeState = .starting
    @Published private(set) var detail = ""
    @Published private(set) var helperVersion: String?
    @Published private(set) var topUpActive = false
    @Published private(set) var manualPause = false
    @Published private(set) var dischargeTarget: Int?
    @Published private(set) var calibration: CalibrationPhase? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(calibration), forKey: "calibrationPhase") }
    }
    @Published private(set) var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published var lastError: String?

    private var wantCharge = true
    private var heatTripped = false
    private var evaluating = false
    private var pendingEvaluation = false
    private var timer: Timer?
    private var blinkTimer: Timer?
    private var blinkOn = false
    private var sleepAssertion: IOPMAssertionID = 0
    private var clamshellSleepDisabled = false
    private var psSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []

    var helperInstalled: Bool { helperVersion != nil }
    var helperOutdated: Bool { helperVersion != nil && helperVersion != DP.helperVersion }

    func displayPercent(_ b: BatterySnapshot) -> Int {
        prefs.useHardwarePercentage ? Int(b.hardwarePercent.rounded()) : b.percent
    }

    var percent: Int { battery.map(displayPercent) ?? 0 }

    // MARK: Lifecycle

    func start() {
        if let data = UserDefaults.standard.data(forKey: "calibrationPhase"),
           let phase = try? JSONDecoder().decode(CalibrationPhase?.self, from: data) {
            calibration = phase
        }
        Notifier.requestAuthorization()

        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }

        // Re-evaluate immediately on plug/unplug and percentage changes.
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<ChargeController>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in me.tick() }
        }, ctx)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            psSource = src
        }

        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled }
        })

        scheduler.start { [weak self] item in self?.runScheduled(item) }
        tick()
    }

    func shutdown() {
        timer?.invalidate()
        blinkTimer?.invalidate()
        releaseSleepAssertion()
        if prefs.restoreOnQuit {
            helper.resetToSystemDefaultsSync()
        }
        // Otherwise the helper keeps the charge inhibit (limit holds) and re-enables
        // the adapter/LED/sleep itself once we disconnect.
        helper.invalidate()
    }

    func tick() {
        if evaluating { pendingEvaluation = true; return }
        Task { await evaluate() }
    }

    // MARK: Actions

    func setLimit(_ value: Int) {
        prefs.chargeLimit = min(100, max(prefs.minimumLimit, value))
        manualPause = false
        tick()
    }

    func setTopUp(_ on: Bool) {
        topUpActive = on
        if on { manualPause = false; dischargeTarget = nil }
        tick()
    }

    func startDischarge(to target: Int) {
        guard backend.supportsDischarge else { lastError = "This Mac doesn't expose an adapter-disable key."; return }
        dischargeTarget = min(99, max(5, target))
        topUpActive = false
        tick()
    }

    func stopDischarge() {
        dischargeTarget = nil
        tick()
    }

    func setPaused(_ on: Bool) {
        manualPause = on
        if on { topUpActive = false }
        tick()
    }

    func startCalibration() {
        guard backend.supportsDischarge else { lastError = "Calibration needs adapter control, which this Mac doesn't expose."; return }
        topUpActive = false
        dischargeTarget = nil
        manualPause = false
        calibration = .chargeFull
        Notifier.post("Calibration started", "Keep your Mac plugged in. This takes several hours.")
        tick()
    }

    func stopCalibration() {
        calibration = nil
        tick()
    }

    func setLowPowerMode(_ on: Bool) {
        Task {
            _ = await helper.setLowPowerMode(on)
            lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    func setMagSafe(_ mode: MagSafeMode) {
        prefs.magsafeMode = mode
        tick()
    }

    func installHelper() {
        do {
            try helper.install()
            lastError = nil
            Task {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await refreshHelper()
                tick()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func uninstallHelper() {
        do {
            try helper.uninstall()
            helperVersion = nil
            tick()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshHelper() async {
        helperVersion = await helper.version()
    }

    private func runScheduled(_ item: ScheduleItem) {
        switch item.action {
        case .topUp: setTopUp(true)
        case .discharge: startDischarge(to: item.value)
        case .calibrate: startCalibration()
        case .setLimit: topUpActive = false; setLimit(item.value)
        case .pause: setPaused(true)
        case .resume:
            topUpActive = false; manualPause = false; dischargeTarget = nil; tick()
        case .lowPowerOn: setLowPowerMode(true)
        case .lowPowerOff: setLowPowerMode(false)
        }
        Notifier.post("Scheduled task", item.actionString)
    }

    // MARK: Core loop

    private func evaluate() async {
        evaluating = true
        defer {
            evaluating = false
            if pendingEvaluation { pendingEvaluation = false; tick() }
        }

        guard let b = BatteryReader.read(), b.present else {
            state = .noBattery; detail = ""; return
        }
        battery = b
        lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        let pct = displayPercent(b)
        history.record(b, percent: pct)

        if helperVersion == nil { await refreshHelper() }
        guard helperInstalled else {
            state = .helperMissing; detail = "Open Settings → Helper to install it."
            writeStatus(b, pct); return
        }
        guard backend.chargeMethod != .none else {
            state = .unsupported; detail = backend.summary
            writeStatus(b, pct); return
        }
        guard prefs.enabled else {
            await backend.releaseControl()
            setSleepAssertion(false)
            await setClamshellSleepDisabled(false)
            stopBlink()
            await backend.setLED(.system)
            state = .disabled; detail = ""
            writeStatus(b, pct); return
        }

        maybeStartAutoCalibration(b)

        let limit = topUpActive ? 100 : prefs.effectiveLimit
        var charge = true
        var adapter = true
        var newState: ChargeState
        var newDetail = ""

        if let phase = calibration {
            (charge, adapter, newState, newDetail) = stepCalibration(phase, b, pct)
        } else {
            // Heat protection with 2 °C hysteresis.
            if prefs.heatProtectEnabled {
                if b.temperatureC >= prefs.heatMaxTemp { heatTripped = true }
                else if b.temperatureC <= prefs.heatMaxTemp - 2 { heatTripped = false }
            } else {
                heatTripped = false
            }

            if let t = dischargeTarget, pct <= t {
                dischargeTarget = nil
                Notifier.post("Discharge finished", "Battery reached \(pct)%.")
            }
            var target = dischargeTarget
            if target == nil, prefs.automaticDischarge, backend.supportsDischarge, !topUpActive, !manualPause,
               b.externalConnected, pct > limit {
                target = limit
            }

            if let t = target {
                charge = false
                adapter = !b.externalConnected   // only disable the adapter while plugged in
                newState = .discharging
                newDetail = "Discharging to \(t)%"
            } else if manualPause {
                charge = false
                newState = .paused
                newDetail = "Paused manually"
            } else if heatTripped {
                charge = false
                newState = .heatProtect
                newDetail = String(format: "Battery %.1f °C ≥ %.0f °C", b.temperatureC, prefs.heatMaxTemp)
            } else if topUpActive {
                charge = true
                newState = .toppingUp
                newDetail = pct >= 100 ? "Holding at 100%" : "Charging to 100%"
            } else if limit >= 100 {
                charge = true
                newState = .charging
            } else {
                let resumeBelow = prefs.sailingEnabled ? limit - prefs.sailingLevel : limit
                if pct >= limit { charge = false }
                else if pct < resumeBelow { charge = true }
                else { charge = wantCharge }   // inside the sailing band: keep doing what we were doing
                if charge {
                    newState = .charging
                    newDetail = "Charging to \(limit)%"
                } else if pct < limit {
                    newState = .sailing
                    newDetail = "Resumes below \(resumeBelow)%"
                } else {
                    newState = .limitReached
                    newDetail = "Holding at \(limit)%"
                }
            }

            if !b.externalConnected && newState != .discharging {
                newState = .onBattery
                if let m = b.timeRemainingMinutes { newDetail = "\(m / 60)h \(m % 60)m remaining" }
            } else if !b.externalConnected {
                newDetail += " (on battery)"
            }
        }

        wantCharge = charge
        await backend.apply(charge: charge, adapter: adapter,
                            limit: calibration != nil ? 100 : limit, percent: pct)

        // Sleep management. A sleeping Mac can't stop charging at the limit, and an
        // adapter-disabled discharge must not be interrupted by clamshell sleep.
        let plugged = b.externalConnected
        let chargingTowardLimit = charge && limit < 100 && calibration == nil && !backend.limitSurvivesSleep
        let needAssertion = plugged && (
            (chargingTowardLimit && prefs.disableSleepUntilLimit) ||
            (!adapter && prefs.disableSleepWhileDischarging) ||
            calibration != nil)
        setSleepAssertion(needAssertion)
        await setClamshellSleepDisabled(plugged && prefs.disableSleepWhileDischarging && (!adapter || calibration != nil))

        state = newState
        detail = newDetail
        await updateMagSafe(adapterOff: !adapter && plugged, charging: charge && plugged)
        writeStatus(b, pct)
    }

    private func stepCalibration(_ phase: CalibrationPhase, _ b: BatterySnapshot, _ pct: Int)
        -> (Bool, Bool, ChargeState, String) {
        guard b.externalConnected else {
            return (true, true, .calibrating, "Plug in to continue calibration (step \(phase.step)/5)")
        }
        let full = pct >= 100 || b.fullyCharged
        let hold: TimeInterval = 3600
        switch phase {
        case .chargeFull:
            if full { calibration = .holdFull(Date()) }
            return (true, true, .calibrating, "Step 1/5 · Charging to 100%")
        case .holdFull(let start):
            let left = hold - Date().timeIntervalSince(start)
            if left <= 0 { calibration = .dischargeLow }
            return (true, true, .calibrating, "Step 2/5 · Holding at 100% (\(max(0, Int(left / 60))) min)")
        case .dischargeLow:
            if pct <= 10 {
                calibration = .rechargeFull
                return (true, true, .calibrating, "Step 4/5 · Charging to 100%")
            }
            return (false, false, .calibrating, "Step 3/5 · Discharging to 10%")
        case .rechargeFull:
            if full { calibration = .holdFull2(Date()) }
            return (true, true, .calibrating, "Step 4/5 · Charging to 100%")
        case .holdFull2(let start):
            let left = hold - Date().timeIntervalSince(start)
            if left <= 0 { calibration = .returnToLimit }
            return (true, true, .calibrating, "Step 4/5 · Holding at 100% (\(max(0, Int(left / 60))) min)")
        case .returnToLimit:
            let limit = prefs.effectiveLimit
            if pct <= limit || limit >= 100 {
                calibration = nil
                prefs.lastCalibrationDate = Date()
                Notifier.post("Calibration complete", "Battery is back at your \(limit)% limit.")
                return (false, true, .limitReached, "Holding at \(limit)%")
            }
            return (false, false, .calibrating, "Step 5/5 · Discharging to \(limit)%")
        }
    }

    private func maybeStartAutoCalibration(_ b: BatterySnapshot) {
        guard calibration == nil, let days = prefs.autoCalibration.days, b.externalConnected,
              backend.supportsDischarge else { return }
        let last = prefs.lastCalibrationDate ?? .distantPast
        if Date().timeIntervalSince(last) > Double(days) * 86400 {
            startCalibration()
        }
    }

    // MARK: Sleep

    private func willSleep() {
        guard prefs.enabled, helperInstalled, prefs.stopChargingWhenSleeping, calibration == nil, !topUpActive else { return }
        let pct = battery.map(displayPercent) ?? 100
        backend.holdSync(percent: pct, limit: prefs.effectiveLimit)
    }

    private func setSleepAssertion(_ on: Bool) {
        if on, sleepAssertion == 0 {
            var id: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventSystemSleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "DanielPower is managing the battery" as CFString, &id)
            if r == kIOReturnSuccess { sleepAssertion = id }
        } else if !on {
            releaseSleepAssertion()
        }
    }

    private func releaseSleepAssertion() {
        if sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }

    private func setClamshellSleepDisabled(_ on: Bool) async {
        guard on != clamshellSleepDisabled else { return }
        if await helper.setSleepDisabled(on) { clamshellSleepDisabled = on }
    }

    // MARK: MagSafe

    private func updateMagSafe(adapterOff: Bool, charging: Bool) async {
        guard backend.hasMagSafeLED else { return }
        if adapterOff && prefs.magsafeBlinkDischarge {
            startBlink()
            return
        }
        stopBlink()
        let led: MagSafeLED
        switch prefs.magsafeMode {
        case .system: led = .system
        case .off: led = .off
        case .green: led = .green
        case .orange: led = .orange
        case .chargeState: led = adapterOff ? .off : (charging ? .orange : .green)
        }
        await backend.setLED(led)
    }

    private func startBlink() {
        guard blinkTimer == nil else { return }
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.blinkOn.toggle()
                await self.backend.setLED(self.blinkOn ? .orange : .off)
            }
        }
    }

    private func stopBlink() {
        blinkTimer?.invalidate()
        blinkTimer = nil
    }

    // MARK: Status file

    private func writeStatus(_ b: BatterySnapshot, _ pct: Int) {
        let s = DPStatus(
            updated: Date(), enabled: prefs.enabled, state: state.rawValue, detail: detail,
            percent: pct, hardwarePercent: b.hardwarePercent, chargeLimit: prefs.effectiveLimit,
            pluggedIn: b.externalConnected, charging: b.isCharging, temperatureC: b.temperatureC,
            healthPercent: b.healthPercent, cycleCount: b.cycleCount, adapterWatts: b.adapterWatts,
            systemWatts: b.systemLoadWatts, batteryWatts: b.batteryWatts, topUp: topUpActive,
            dischargeTarget: dischargeTarget, calibrationPhase: calibration.map { "step \($0.step)/5" },
            sailing: prefs.sailingEnabled, heatProtect: prefs.heatProtectEnabled, lowPowerMode: lowPowerMode)
        if let data = try? DPStatus.encoder.encode(s) {
            try? data.write(to: DP.statusFile, options: .atomic)
        }
    }
}
