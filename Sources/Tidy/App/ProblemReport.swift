import AppKit
import TidyCore

/// A plain text file the buyer can attach to a support email. Nothing is sent
/// by Tidy; the person reads it, saves it and decides.
@MainActor
enum ProblemReport {
    static func save(env: TidyEnvironment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Tidy-problem-report.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? text(env: env).write(to: url, atomically: true, encoding: .utf8)
        Finder.reveal(url)
    }

    static func text(env: TidyEnvironment) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        let disk = DiskInfo.read(volume: env.volume)
        let log = (try? String(contentsOf: env.historyFile, encoding: .utf8)) ?? "(no history)"
        return """
        Describe the problem here:


        --- Added by Tidy (read before sending) ---
        Tidy \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(chip)
        Free space: \(disk.map { ByteFormat.string($0.available) } ?? "unknown")

        Recent history:
        \(String(log.suffix(20_000)).replacingOccurrences(of: env.home.path, with: "~"))
        """
    }
}
