import Foundation

public enum DP {
    public static let appBundleID = "com.daniel.DanielPower"
    public static let helperLabel = "com.daniel.DanielPower.helper"
    /// Bump when the helper's XPC surface changes; the app offers a reinstall on mismatch.
    public static let helperVersion = "1.0.0"
    public static let helperInstallPath = "/Library/PrivilegedHelperTools/com.daniel.DanielPower.helper"
    public static let helperPlistPath = "/Library/LaunchDaemons/com.daniel.DanielPower.helper.plist"
    public static let urlScheme = "danielpower"

    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("DanielPower", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var statusFile: URL { supportDirectory.appendingPathComponent("status.json") }
    public static var historyFile: URL { supportDirectory.appendingPathComponent("history.csv") }

    /// Code-signing requirement the helper enforces on connecting clients.
    /// If a Team ID was baked in at build time, the client must also be signed by that team.
    public static var clientRequirement: String {
        var req = "identifier \"\(appBundleID)\""
        if let team = BuildConfig.teamID, !team.isEmpty {
            req += " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        }
        return req
    }
}
