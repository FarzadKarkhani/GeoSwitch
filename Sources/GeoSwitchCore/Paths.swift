import Foundation

/// Fixed locations and identifiers shared by the app, the helper, the CLI and the scripts.
public enum GeoSwitchPaths {
    public static let helperLabel = "com.geoswitch.helper"
    public static let appBundleID = "com.geoswitch.app"

    /// Unix socket the helper listens on. Owned by the installing user, mode 0600.
    public static let socketPath = "/var/run/com.geoswitch.helper.sock"

    public static let helperBinary = "/Library/PrivilegedHelperTools/com.geoswitch.helper"
    public static let launchDaemonPlist = "/Library/LaunchDaemons/com.geoswitch.helper.plist"
    public static let supportDir = "/Library/Application Support/GeoSwitch"
    public static let stateFile = supportDir + "/state.json"
    public static let eventsFile = supportDir + "/events.json"
    public static let pfRulesFile = supportDir + "/pf-rules.conf"
    public static let installedRecoveryScript = supportDir + "/geoswitch-recovery.sh"

    public static let hostsFile = "/etc/hosts"
    public static let hostsBackup = "/etc/hosts.geoswitch.bak"

    /// pf anchor under com.apple/* so the stock /etc/pf.conf already evaluates it.
    public static let pfAnchor = "com.apple/geoswitch"

    public static let hostsBeginMarker = "# BEGIN GeoSwitch (managed block, do not edit)"
    public static let hostsEndMarker = "# END GeoSwitch"

    public static let protocolVersion = 1
}
