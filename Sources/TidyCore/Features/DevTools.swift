import Foundation

/// Runs the few macOS commands the Speed page needs.
public struct ToolOutput: Sendable {
    public let ok: Bool
    public let text: String
    /// Bytes the tool says it freed or would free, when it prints that.
    public let bytes: Int64?
}

public enum ToolRunner {
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin",
                              "/Applications/Docker.app/Contents/Resources/bin"]

    public static func path(for tool: String) -> String? {
        searchPaths.map { $0 + "/" + tool }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func isAvailable(_ tool: String) -> Bool { path(for: tool) != nil }

    /// Docker needs its background service running.
    public static func dockerIsRunning() -> Bool {
        run("docker", ["info", "--format", "{{.ServerVersion}}"], timeout: 15).ok
    }

    @discardableResult
    public static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 300) -> ToolOutput {
        guard let exe = path(for: tool) else { return ToolOutput(ok: false, text: "\(tool) is not installed", bytes: nil) }
        return runAbsolute(exe, arguments, timeout: timeout)
    }

    /// Runs one executable by its full path. Callers pass fixed paths only.
    @discardableResult
    public static func runAbsolute(_ exe: String, _ arguments: [String], timeout: TimeInterval = 300) -> ToolOutput {
        guard FileManager.default.isExecutableFile(atPath: exe) else { return ToolOutput(ok: false, text: "\(exe) not found", bytes: nil) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":") + ":/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ANALYTICS"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return ToolOutput(ok: false, text: error.localizedDescription, bytes: nil) }
        let deadline = Date().addingTimeInterval(timeout)
        var data = Data()
        let reader = DispatchQueue(label: "tidy.tool.read")
        let group = DispatchGroup()
        group.enter()
        reader.async { data = pipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        group.wait()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return ToolOutput(ok: process.terminationStatus == 0, text: text, bytes: parseBytes(text))
    }

    /// "free approximately 4.8GB" (brew), "Total reclaimed space: 1.2GB" (docker).
    static func parseBytes(_ text: String) -> Int64? {
        let pattern = #"(?:approximately|reclaimed space:)\s*([\d.,]+)\s*([KMGT]?B)"#
        guard let match = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let part = String(text[match])
        guard let numRange = part.range(of: #"[\d.,]+"#, options: .regularExpression),
              let value = Double(part[numRange].replacingOccurrences(of: ",", with: "")) else { return nil }
        let unit = part.uppercased()
        let factor: Double = unit.hasSuffix("TB") ? 1e12 : unit.hasSuffix("GB") ? 1e9 : unit.hasSuffix("MB") ? 1e6 : unit.hasSuffix("KB") ? 1e3 : 1
        return Int64(value * factor)
    }

    /// Local Time Machine snapshots (read only).
    public static func localSnapshots() -> [String] {
        let out = run("tmutil", ["listlocalsnapshots", "/"], timeout: 20)
        guard out.ok else { return [] }
        return out.text.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("com.apple.TimeMachine") }
    }
}

