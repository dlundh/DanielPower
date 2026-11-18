import Foundation
import ObjectiveC

/// Wrapper around the private PowerUI.framework `PowerUISmartChargeClient` (macOS 26+).
///
/// This is the "Manual Charge Limit" (MCL) behind macOS's own charge-limit setting. powerd applies
/// it to the SMC (`CHLT`), so the limit holds even while the Mac sleeps. AlDente's `PowerUIBackend`
/// uses the same selectors. Works without entitlements; accepts limits 80…100.
final class PowerUIClient {
    private typealias BoolNoArg = @convention(c) (AnyObject, Selector) -> Bool
    private typealias QErr = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias CErr = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8
    private typealias BErr = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
    private typealias SetLimit = @convention(c) (AnyObject, Selector, UInt8, UnsafeMutablePointer<NSError?>?) -> Bool

    private let client: NSObject

    static let validRange = 80...100

    /// nil when PowerUI or MCL isn't available on this macOS.
    init?() {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type else { return nil }
        let initSel = NSSelectorFromString("initWithClientName:")
        guard cls.instancesRespond(to: initSel),
              let allocated = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              let c = allocated.perform(initSel, with: "DanielPower")?.takeUnretainedValue() as? NSObject
        else { return nil }
        client = c
        guard isSupported else { return nil }
    }

    private func imp<T>(_ name: String, _ type: T.Type) -> (Selector, T)? {
        let sel = NSSelectorFromString(name)
        guard client.responds(to: sel) else { return nil }
        return (sel, unsafeBitCast(client.method(for: sel), to: type))
    }

    var isSupported: Bool {
        guard let (s, f) = imp("isMCLSupported", BoolNoArg.self) else { return false }
        return f(client, s)
    }

    var isEnabled: Bool {
        guard let (s, f) = imp("isMCLCurrentlyEnabled:", QErr.self) else { return false }
        var e: NSError?
        return f(client, s, &e) == 1 && e == nil
    }

    @discardableResult
    func enable() -> Bool {
        guard let (s, f) = imp("enableMCL:", BErr.self) else { return false }
        var e: NSError?
        return f(client, s, &e) && e == nil
    }

    var limit: Int? {
        guard let (s, f) = imp("getMCLLimitWithError:", CErr.self) else { return nil }
        var e: NSError?
        let v = f(client, s, &e)
        return e == nil ? Int(v) : nil
    }

    /// Sets the MCL limit (80…100), enabling MCL first if needed.
    @discardableResult
    func setLimit(_ value: Int) -> Bool {
        guard Self.validRange.contains(value), let (s, f) = imp("setMCLLimit:error:", SetLimit.self) else { return false }
        if !isEnabled { enable() }
        var e: NSError?
        let ok = f(client, s, UInt8(value), &e)
        return ok && e == nil
    }
}
