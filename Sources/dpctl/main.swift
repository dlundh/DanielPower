import Foundation
import DPShared

// dpctl — command-line control for DanielPower.
//
//   dpctl status [--json]
//   dpctl keys                     show which SMC control keys this Mac has
//   dpctl limit 80
//   dpctl topup on|off
//   dpctl discharge 50|stop
//   dpctl pause | resume
//   dpctl calibrate start|stop
//   dpctl sailing on|off | heat on|off
//   dpctl magsafe system|charge|green|orange|off
//   dpctl lpm on|off
//   dpctl enable | disable

let args = Array(CommandLine.arguments.dropFirst())

func usage() -> Never {
    print("""
    usage: dpctl <command> [arg]
      status [--json]          current battery and DanielPower state
      keys                     SMC control keys available on this Mac
      limit <20-100>           set the charge limit
      topup on|off             charge to 100% (and hold) / back to limit
      discharge <pct>|stop     discharge while plugged in
      pause | resume           pause charging / back to normal
      calibrate start|stop
      sailing on|off           heat on|off
      magsafe system|charge|green|orange|off
      lpm on|off               Low Power Mode
      enable | disable         turn charge control on/off
    """)
    exit(2)
}

func send(_ path: String) {
    let url = "\(DP.urlScheme)://\(path)"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g", url]
    do { try p.run(); p.waitUntilExit() } catch {
        FileHandle.standardError.write(Data("failed to open \(url)\n".utf8)); exit(1)
    }
    if p.terminationStatus != 0 { exit(p.terminationStatus) }
    print("→ \(url)")
}

guard let cmd = args.first else { usage() }
let arg = args.count > 1 ? args[1] : ""

switch cmd {
case "status":
    guard let data = try? Data(contentsOf: DP.statusFile),
          let s = try? DPStatus.decoder.decode(DPStatus.self, from: data) else {
        print("No status yet — is DanielPower running?"); exit(1)
    }
    if arg == "--json" { print(String(decoding: data, as: UTF8.self)); exit(0) }
    let age = Int(Date().timeIntervalSince(s.updated))
    print("""
    \(s.percent)% (hardware \(String(format: "%.1f", s.hardwarePercent))%) · \(s.state)\(s.detail.isEmpty ? "" : " — \(s.detail)")
    Limit \(s.chargeLimit)%\(s.topUp ? " · top-up" : "")\(s.dischargeTarget.map { " · discharging to \($0)%" } ?? "")\(s.calibrationPhase.map { " · calibrating \($0)" } ?? "")
    \(s.pluggedIn ? "Plugged in" : "On battery")\(s.adapterWatts.map { String(format: " (%.0f W adapter)", $0) } ?? "") · battery \(String(format: "%+.1f", s.batteryWatts)) W\(s.systemWatts.map { String(format: " · system %.1f W", $0) } ?? "")
    \(String(format: "%.1f", s.temperatureC)) °C · health \(String(format: "%.1f", s.healthPercent))% · \(s.cycleCount) cycles
    Sailing \(s.sailing ? "on" : "off") · heat protection \(s.heatProtect ? "on" : "off") · Low Power Mode \(s.lowPowerMode ? "on" : "off")
    (updated \(age)s ago)
    """)
case "keys":
    guard SMC.open() else { print("Could not open AppleSMC"); exit(1) }
    if arg == "--all" || arg == "--prefix" {
        let prefix = args.count > 2 ? args[2] : ""
        for k in SMC.allKeys() where k.hasPrefix(prefix) {
            let v = SMC.read(k).map { $0.map { String(format: "%02x", $0) }.joined(separator: " ") } ?? "(unreadable)"
            print("\(k)  \(v)")
        }
        exit(0)
    }
    for k in [SMCKey.chlt, SMCKey.chte, SMCKey.ch0b, SMCKey.ch0c, SMCKey.chie, SMCKey.ch0j, SMCKey.ch0i, SMCKey.aclc, SMCKey.bclm, SMCKey.chwa] {
        if let v = SMC.read(k) {
            print("\(k)  present  value=\(v.map { String(format: "%02x", $0) }.joined(separator: " "))")
        } else {
            print("\(k)  —")
        }
    }
case "limit":
    guard let v = Int(arg), (20...100).contains(v) else { usage() }
    send("limit/\(v)")
case "topup", "sailing", "heat", "lpm", "calibrate":
    guard !arg.isEmpty else { usage() }
    send("\(cmd)/\(arg)")
case "discharge":
    guard !arg.isEmpty else { usage() }
    send("discharge/\(arg)")
case "magsafe":
    guard ["system", "charge", "green", "orange", "off"].contains(arg) else { usage() }
    send("magsafe/\(arg)")
case "pause", "resume", "enable", "disable":
    send(cmd)
default:
    usage()
}
