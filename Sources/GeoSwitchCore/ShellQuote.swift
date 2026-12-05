import Foundation

/// Quoting for the one place the app builds a command line for an administrator prompt.
public enum ShellQuote {
    /// POSIX single-quote quoting: abc'd -> 'abc'\''d'
    public static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Escapes a string for use inside an AppleScript double-quoted literal.
    public static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    public static func appleScriptAdminCommand(_ shellCommand: String, prompt: String? = nil) -> String {
        var script = "do shell script \"\(appleScriptEscape(shellCommand))\" with administrator privileges"
        if let prompt { script += " with prompt \"\(appleScriptEscape(prompt))\"" }
        return script
    }
}
