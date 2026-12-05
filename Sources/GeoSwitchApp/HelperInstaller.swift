import Foundation
import GeoSwitchCore

/// Installs/removes the root helper through the standard macOS administrator prompt.
///
/// Why not SMJobBless / SMAppService / a Network Extension? SMJobBless needs a Developer ID signature that
/// matches the app, Network Extensions need a paid-account entitlement, and SMAppService daemons need a signed,
/// approved app bundle. With ad-hoc signing the dependable route is: one administrator prompt that runs a script,
/// which copies the helper into root-owned locations and registers a LaunchDaemon with launchctl.
enum HelperInstaller {
    enum InstallError: LocalizedError {
        case missingResource(String)
        case cancelled
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .missingResource(let r): return "The app bundle is missing \(r). Re-download GeoSwitch."
            case .cancelled: return "The administrator prompt was cancelled."
            case .failed(let m): return m
            }
        }
    }

    static var helperIsInstalled: Bool { FileManager.default.fileExists(atPath: GeoSwitchPaths.launchDaemonPlist) }

    private static var resources: URL? { Bundle.main.resourceURL }

    private static func bundled(_ relative: String) throws -> String {
        guard let url = resources?.appendingPathComponent(relative), FileManager.default.fileExists(atPath: url.path) else {
            throw InstallError.missingResource(relative)
        }
        return url.path
    }

    static func install() throws {
        let script = try bundled("scripts/install-helper.sh")
        let helper = try bundled("helper/GeoSwitchHelper")
        let recovery = try bundled("scripts/geoswitch-recovery.sh")
        let command = "/bin/bash \(ShellQuote.quote(script)) --uid \(getuid()) --helper \(ShellQuote.quote(helper)) --recovery \(ShellQuote.quote(recovery))"
        try runAsAdmin(command, prompt: "GeoSwitch needs to install its background helper so it can edit /etc/hosts and the firewall.")
    }

    /// Uses the root-owned installed copy of the script when there is one; the bundled copy otherwise.
    private static func recoveryScript() throws -> String {
        if FileManager.default.fileExists(atPath: GeoSwitchPaths.installedRecoveryScript) { return GeoSwitchPaths.installedRecoveryScript }
        return try bundled("scripts/geoswitch-recovery.sh")
    }

    static func uninstall() throws {
        let command = "/bin/bash \(ShellQuote.quote(try recoveryScript())) --uninstall"
        try runAsAdmin(command, prompt: "GeoSwitch will remove all blocks and uninstall its helper.")
    }

    /// Emergency path when the helper cannot be reached: removes every block and disables the helper.
    static func emergencyRecovery() throws {
        let command = "/bin/bash \(ShellQuote.quote(try recoveryScript()))"
        try runAsAdmin(command, prompt: "GeoSwitch will remove all blocks and disable its helper.")
    }

    private static func runAsAdmin(_ shellCommand: String, prompt: String) throws {
        let script = ShellQuote.appleScriptAdminCommand(shellCommand, prompt: prompt)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let err = Pipe(), out = Pipe()
        p.standardError = err
        p.standardOutput = out
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        _ = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let text = String(data: errData, encoding: .utf8) ?? ""
            if text.contains("-128") || text.localizedCaseInsensitiveContains("canceled") || text.localizedCaseInsensitiveContains("cancelled") {
                throw InstallError.cancelled
            }
            throw InstallError.failed(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "The command failed." : text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
