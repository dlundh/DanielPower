import Foundation
import AppKit
import DPShared

/// Talks to the root helper over XPC.
final class HelperClient {
    private var connection: NSXPCConnection?
    private let queue = DispatchQueue(label: "DanielPower.HelperClient")

    private func proxy(_ onError: @escaping (Error) -> Void) -> DPHelperProtocol? {
        queue.sync {
            if connection == nil {
                let c = NSXPCConnection(machServiceName: DP.helperLabel, options: .privileged)
                c.remoteObjectInterface = NSXPCInterface(with: DPHelperProtocol.self)
                c.invalidationHandler = { [weak self] in self?.queue.async { self?.connection = nil } }
                c.interruptionHandler = { [weak self] in self?.queue.async { self?.connection = nil } }
                c.resume()
                connection = c
            }
            return connection?.remoteObjectProxyWithErrorHandler(onError) as? DPHelperProtocol
        }
    }

    private func call<T>(_ fallback: T, _ body: @escaping (DPHelperProtocol, @escaping (T) -> Void) -> Void) async -> T {
        await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
            let once = Once()
            guard let p = proxy({ _ in once.run { cont.resume(returning: fallback) } }) else {
                once.run { cont.resume(returning: fallback) }
                return
            }
            body(p) { value in once.run { cont.resume(returning: value) } }
            // Never hang the controller if the helper is wedged.
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.run { cont.resume(returning: fallback) } }
        }
    }

    func version() async -> String? {
        await call(nil) { p, done in p.getVersion { done($0) } }
    }

    @discardableResult
    func write(_ key: String, _ bytes: [UInt8]) async -> Bool {
        await call(Int32(-1)) { p, done in p.writeSMC(key: key, value: Data(bytes)) { done($0) } } == 0
    }

    @discardableResult
    func setSleepDisabled(_ disabled: Bool) async -> Bool {
        await call(false) { p, done in p.setSleepDisabled(disabled) { done($0) } }
    }

    @discardableResult
    func setLowPowerMode(_ enabled: Bool) async -> Bool {
        await call(false) { p, done in p.setLowPowerMode(enabled) { done($0) } }
    }

    /// Blocking variant for applicationWillTerminate.
    func resetToSystemDefaultsSync(timeout: TimeInterval = 3) {
        let sem = DispatchSemaphore(value: 0)
        let p = proxy { _ in sem.signal() }
        p?.resetToSystemDefaults { _ in sem.signal() }
        _ = sem.wait(timeout: .now() + timeout)
    }

    /// Synchronous single SMC write (used right before system sleep).
    func writeSync(_ key: String, _ bytes: [UInt8], timeout: TimeInterval = 2) {
        let sem = DispatchSemaphore(value: 0)
        let p = proxy { _ in sem.signal() }
        p?.writeSMC(key: key, value: Data(bytes)) { _ in sem.signal() }
        _ = sem.wait(timeout: .now() + timeout)
    }

    func invalidate() {
        queue.sync { connection?.invalidate(); connection = nil }
    }

    // MARK: Install / uninstall (admin prompt)

    enum InstallError: LocalizedError {
        case missingResource(String), script(String)
        var errorDescription: String? {
            switch self {
            case .missingResource(let s): return "Missing bundled file: \(s). Build with ./build.sh."
            case .script(let s): return s
            }
        }
    }

    func install() throws {
        let bundle = Bundle.main.bundleURL
        let helper = bundle.appendingPathComponent("Contents/Library/LaunchServices/\(DP.helperLabel)").path
        guard let script = Bundle.main.path(forResource: "install-helper", ofType: "sh") else {
            throw InstallError.missingResource("install-helper.sh")
        }
        guard FileManager.default.fileExists(atPath: helper) else { throw InstallError.missingResource(helper) }
        invalidate()
        try runAdmin("/bin/bash \(quoted(script)) \(quoted(helper))")
    }

    func uninstall() throws {
        guard let script = Bundle.main.path(forResource: "uninstall-helper", ofType: "sh") else {
            throw InstallError.missingResource("uninstall-helper.sh")
        }
        invalidate()
        try runAdmin("/bin/bash \(quoted(script))")
    }

    private func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private func runAdmin(_ command: String) throws {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges with prompt \"DanielPower needs to install its battery helper.\""
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err { throw InstallError.script(err[NSAppleScript.errorMessage] as? String ?? "Install failed") }
    }
}

final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ f: () -> Void) {
        lock.lock()
        if done { lock.unlock(); return }
        done = true
        lock.unlock()
        f()
    }
}
