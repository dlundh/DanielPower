import Foundation
import DPShared
import os

let log = Logger(subsystem: DP.helperLabel, category: "helper")

// MARK: - Safety

enum Safety {
    /// Puts the Mac back to stock behaviour: charging allowed, adapter on, LED automatic, sleep allowed.
    @discardableResult
    static func restoreDefaults() -> Bool {
        var ok = true
        if SMC.exists(SMCKey.chte) { ok = SMC.write(SMCKey.chte, SMCValues.chte(inhibit: false)) == 0 && ok }
        if SMC.exists(SMCKey.ch0b) { ok = SMC.write(SMCKey.ch0b, SMCValues.ch0bc(inhibit: false)) == 0 && ok }
        if SMC.exists(SMCKey.ch0c) { ok = SMC.write(SMCKey.ch0c, SMCValues.ch0bc(inhibit: false)) == 0 && ok }
        // Lift a direct sub-80% CHLT hold (values 80–100 belong to macOS's own charge limit; leave those).
        if var b = SMC.read(SMCKey.chlt), !b.isEmpty, b[0] < 80 { b[0] = 100; SMC.write(SMCKey.chlt, b) }
        enableAdapter()
        if SMC.exists(SMCKey.aclc) { SMC.write(SMCKey.aclc, [MagSafeLED.system.rawValue]) }
        _ = Shell.run("/usr/bin/pmset", ["-a", "disablesleep", "0"])
        return ok
    }

    /// Never leave the adapter disabled without a client managing it — the Mac would drain to empty.
    static func enableAdapter() {
        if SMC.exists(SMCKey.chie) { SMC.write(SMCKey.chie, SMCValues.chie(adapterOff: false)) }
        if SMC.exists(SMCKey.ch0j) { SMC.write(SMCKey.ch0j, SMCValues.ch0j(adapterOff: false)) }
        if SMC.exists(SMCKey.ch0i) { SMC.write(SMCKey.ch0i, SMCValues.ch0i(adapterOff: false)) }
    }
}

enum Shell {
    @discardableResult
    static func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

// MARK: - Service

final class HelperService: NSObject, DPHelperProtocol {
    func getVersion(reply: @escaping (String) -> Void) {
        reply(DP.helperVersion)
    }

    func writeSMC(key: String, value: Data, reply: @escaping (Int32) -> Void) {
        guard key.utf8.count == 4, SMCKey.writable.contains(key) else {
            log.error("rejected write to non-allow-listed key \(key, privacy: .public)")
            reply(-10)
            return
        }
        guard let expected = SMC.size(of: key), expected == value.count else {
            reply(-11)
            return
        }
        let r = SMC.write(key, [UInt8](value))
        if r != 0 { log.error("SMC write \(key, privacy: .public) failed: \(r)") }
        reply(r)
    }

    func setSleepDisabled(_ disabled: Bool, reply: @escaping (Bool) -> Void) {
        let r = Shell.run("/usr/bin/pmset", ["-a", "disablesleep", disabled ? "1" : "0"])
        log.info("disablesleep \(disabled) -> \(r)")
        reply(r == 0)
    }

    func setLowPowerMode(_ enabled: Bool, reply: @escaping (Bool) -> Void) {
        let r = Shell.run("/usr/bin/pmset", ["-a", "lowpowermode", enabled ? "1" : "0"])
        reply(r == 0)
    }

    func resetToSystemDefaults(reply: @escaping (Bool) -> Void) {
        reply(Safety.restoreDefaults())
    }
}

// MARK: - Listener

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let service = HelperService()
    private let lock = NSLock()
    private var clients = 0

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        // Only our signed app may talk to us.
        c.setCodeSigningRequirement(DP.clientRequirement)
        c.exportedInterface = NSXPCInterface(with: DPHelperProtocol.self)
        c.exportedObject = service
        c.invalidationHandler = { [weak self] in self?.clientGone() }
        lock.lock(); clients += 1; lock.unlock()
        c.resume()
        return true
    }

    private func clientGone() {
        lock.lock()
        clients = max(0, clients - 1)
        let remaining = clients
        lock.unlock()
        guard remaining == 0 else { return }
        // App quit or crashed. Keep any charge inhibit (the limit holds, like AlDente),
        // but never leave the adapter off, LEDs overridden, or sleep disabled.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            self.lock.lock(); let n = self.clients; self.lock.unlock()
            guard n == 0 else { return }
            log.info("no clients left; re-enabling adapter and sleep")
            Safety.enableAdapter()
            if SMC.exists(SMCKey.aclc) { SMC.write(SMCKey.aclc, [MagSafeLED.system.rawValue]) }
            Shell.run("/usr/bin/pmset", ["-a", "disablesleep", "0"])
        }
    }
}

// MARK: - Main

guard SMC.open() else {
    log.fault("could not open AppleSMC")
    exit(1)
}

signal(SIGTERM, SIG_IGN)
let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigterm.setEventHandler {
    log.info("SIGTERM: restoring defaults")
    Safety.restoreDefaults()
    exit(0)
}
sigterm.resume()

let delegate = ListenerDelegate()
let listener = NSXPCListener(machServiceName: DP.helperLabel)
listener.delegate = delegate
listener.resume()
log.info("DanielPower helper \(DP.helperVersion, privacy: .public) running")
dispatchMain()
