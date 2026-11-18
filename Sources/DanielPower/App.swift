import SwiftUI
import AppKit
import DPShared

@main
struct DanielPowerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = ChargeController.shared
    @StateObject private var prefs = Prefs.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(controller)
                .environmentObject(prefs)
                .environmentObject(controller.history)
        } label: {
            MenuBarLabel()
                .environmentObject(controller)
                .environmentObject(prefs)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(controller)
                .environmentObject(prefs)
                .environmentObject(controller.history)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { ChargeController.shared.start() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { urls.forEach(URLCommands.handle) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { ChargeController.shared.shutdown() }
    }
}

/// danielpower://<command>/<argument>
///
///   limit/80            set charge limit
///   topup/on|off        top up to 100%
///   discharge/50|stop   discharge to a percentage
///   pause / resume      pause charging / back to normal
///   calibrate/start|stop
///   sailing/on|off   heat/on|off   enable|disable
///   magsafe/system|charge|green|orange|off
///   lpm/on|off          Low Power Mode
///
/// Use from Shortcuts with "Open URL", from Terminal with `open -g`, or via `dpctl`.
@MainActor
enum URLCommands {
    static func handle(_ url: URL) {
        guard url.scheme?.lowercased() == DP.urlScheme else { return }
        let c = ChargeController.shared
        let p = Prefs.shared
        let cmd = (url.host ?? "").lowercased()
        let arg = url.pathComponents.dropFirst().first?.lowercased() ?? ""
        let on = ["on", "1", "true", "start", "yes", ""].contains(arg)

        switch cmd {
        case "limit": if let v = Int(arg) { c.setTopUp(false); c.setLimit(v) }
        case "topup": c.setTopUp(on)
        case "discharge":
            if let v = Int(arg) { c.startDischarge(to: v) } else { c.stopDischarge() }
        case "pause": c.setPaused(true)
        case "resume": c.setPaused(false); c.setTopUp(false); c.stopDischarge()
        case "calibrate": on ? c.startCalibration() : c.stopCalibration()
        case "sailing": p.sailingEnabled = on; c.tick()
        case "heat": p.heatProtectEnabled = on; c.tick()
        case "enable": p.enabled = true; c.tick()
        case "disable": p.enabled = false; c.tick()
        case "magsafe":
            let map: [String: MagSafeMode] = ["system": .system, "charge": .chargeState, "green": .green, "orange": .orange, "off": .off]
            if let m = map[arg] { c.setMagSafe(m) }
        case "lpm": c.setLowPowerMode(on)
        default: break
        }
    }
}
