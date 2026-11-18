import Foundation

/// XPC surface of the privileged helper.
///
/// Unlike AlDente's helper (which exposes generic `setSMCByte`/`setSMCByte32` for any key),
/// writes here are restricted to an allow-list of battery/charging/LED keys inside the helper.
@objc public protocol DPHelperProtocol {
    func getVersion(reply: @escaping (String) -> Void)
    func writeSMC(key: String, value: Data, reply: @escaping (Int32) -> Void)
    func setSleepDisabled(_ disabled: Bool, reply: @escaping (Bool) -> Void)
    func setLowPowerMode(_ enabled: Bool, reply: @escaping (Bool) -> Void)
    /// Re-enables charging and the adapter, resets the MagSafe LED and re-enables sleep.
    func resetToSystemDefaults(reply: @escaping (Bool) -> Void)
}
