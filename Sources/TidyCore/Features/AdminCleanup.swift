import Foundation
#if canImport(AppKit)
import AppKit
#endif

// Administrator cleanups.
//
// Tidy has no background helper and never holds admin rights. Each cleanup
// builds a short script from fixed templates, with paths that passed the
// AdminValidator, and asks macOS to run it with administrator privileges.
// macOS shows its own password / Touch ID dialog every time. Nothing here
// runs without the user pressing a button and confirming.

#if canImport(AppKit)
/// Runs one maintenance command as administrator. It removes no files.
public enum AdminRunner {
    public struct Outcome: Sendable {
        public let cancelled: Bool
        public let succeeded: Set<String>
        public let failed: Set<String>
        public let error: String?
    }

    /// Runs the script with administrator privileges. macOS shows its own
    /// password / Touch ID dialog. NSAppleScript must run on the main thread.
    @MainActor
    public static func run(script: String, ids: [String]) -> Outcome {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with prompt \"Tidy needs your permission to run this maintenance task.\" with administrator privileges"
        var errorInfo: NSDictionary?
        guard let apple = NSAppleScript(source: source) else {
            return Outcome(cancelled: false, succeeded: [], failed: Set(ids), error: "Could not prepare the command.")
        }
        let result = apple.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = errorInfo[NSAppleScript.errorNumber] as? Int
            let message = errorInfo[NSAppleScript.errorMessage] as? String
            if code == -128 { return Outcome(cancelled: true, succeeded: [], failed: [], error: nil) }
            return Outcome(cancelled: false, succeeded: [], failed: Set(ids), error: message)
        }
        var ok = Set<String>(), bad = Set<String>()
        for line in (result.stringValue ?? "").split(whereSeparator: \.isNewline) {
            if line.hasPrefix("OK:") { ok.insert(String(line.dropFirst(3))) }
            else if line.hasPrefix("FAIL:") { bad.insert(String(line.dropFirst(5))) }
        }
        return Outcome(cancelled: false, succeeded: ok, failed: Set(ids).subtracting(ok).union(bad), error: nil)
    }
}
#endif
