import Foundation

// MARK: - Versioned developer files (Android SDK, Gradle)

/// One installed version of a developer component. Older versions are the
/// usual space savers; the newest of each kind is marked so it is not removed by mistake.
public struct DevVersion: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let group: String          // "Android platforms", "NDK", ...
    public let version: String
    public let bytes: Int64
    public let isNewest: Bool
    public let identity: FileIdentity?

    public var picked: PickedFile { PickedFile(url: url, title: "\(group) \(version)", bytes: bytes, identity: identity) }
    public var advice: String {
        isNewest ? "Newest installed. Keep unless you no longer build for it."
                 : "Older version. Android Studio or Gradle downloads it again if a project needs it."
    }
}

public struct DevVersionFinder: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    static let sdkGroups: [(folder: String, title: String)] = [
        ("platforms", "Android platform"), ("build-tools", "Android build-tools"), ("ndk", "Android NDK"),
        ("cmake", "Android CMake"), ("sources", "Android sources"), ("system-images", "Android system image")
    ]

    public func scan() async throws -> [DevVersion] {
        let fm = FileManager.default
        var result: [DevVersion] = []
        func collect(_ folder: URL, group: String, nested: Bool = false) throws {
            guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
            var dirs: [URL] = []
            for name in names where !name.hasPrefix(".") && !name.hasSuffix(".lock") && name != "CACHEDIR.TAG" {
                let url = folder.appendingPathComponent(name)
                guard PathPattern.isRealDirectory(url) else { continue }
                if nested {
                    // system-images/<api>/<vendor>/<abi>: list each api level.
                    dirs.append(url)
                } else { dirs.append(url) }
            }
            let newest = dirs.map(\.lastPathComponent).max { $0.compare($1, options: .numeric) == .orderedAscending }
            let ledger = FileSizer.Ledger()
            for url in dirs {
                try Task.checkCancellation()
                let m = FileSizer.measure(url, ledger: ledger)
                guard m.bytes > 0 else { continue }
                result.append(DevVersion(url: url, group: group, version: url.lastPathComponent, bytes: m.bytes,
                                         isNewest: url.lastPathComponent == newest, identity: FileIdentity.of(url)))
            }
        }
        let sdk = env.homePath("Library/Android/sdk")
        for g in DevVersionFinder.sdkGroups { try collect(sdk.appendingPathComponent(g.folder), group: g.title) }
        try collect(env.homePath(".gradle/wrapper/dists"), group: "Gradle")
        return result.sorted { ($0.group, $0.bytes) < ($1.group, $1.bytes) }.sorted { $0.bytes > $1.bytes }
    }
}

// MARK: - Command-line tool cleanups

/// A cleanup done by a tool's own command (brew, docker). The commands are
/// fixed in code, never built from user input, and each one is previewed
/// first and run only after the user confirms.
public struct ToolAction: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let detail: String
    public let tool: String                 // "brew", "docker"
    public let previewArguments: [String]
    public let runArguments: [String]
    public let risk: String                 // what the user should know
    /// Preview output is the size report itself (docker system df).
    public let previewIsReport: Bool

    public static let all: [ToolAction] = [
        ToolAction(id: "brew.cleanup", title: "Homebrew: remove old versions and downloads",
                   detail: "Old formula versions, cached downloads and old Homebrew runtimes.",
                   tool: "brew", previewArguments: ["cleanup", "-n"], runArguments: ["cleanup"],
                   risk: "Homebrew keeps only the current versions. Nothing you use is removed.", previewIsReport: false),
        ToolAction(id: "brew.autoremove", title: "Homebrew: remove unused dependencies",
                   detail: "Packages installed only as dependencies that nothing needs any more.",
                   tool: "brew", previewArguments: ["autoremove", "-n"], runArguments: ["autoremove"],
                   risk: "Read the list first. A tool you run by hand but never installed directly could be listed.", previewIsReport: false),
        ToolAction(id: "docker.prune", title: "Docker: remove stopped containers and unused data",
                   detail: "Stopped containers, unused networks, untagged images and dangling build cache.",
                   tool: "docker", previewArguments: ["system", "df"], runArguments: ["system", "prune", "-f"],
                   risk: "Stopped containers are deleted. Their data is lost unless it lives in a volume. Volumes are kept.", previewIsReport: true),
        ToolAction(id: "docker.builder", title: "Docker: clear all build cache",
                   detail: "Every Docker build cache layer.",
                   tool: "docker", previewArguments: ["system", "df"], runArguments: ["builder", "prune", "-af"],
                   risk: "The next image build starts from scratch and takes longer once.", previewIsReport: true)
    ]
}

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

// MARK: - Stray files

/// Loose files and folders that sit where nothing normally belongs: in the
/// root of /Users or loose in the home folder. Shown only; the user decides.
public struct StrayItem: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let bytes: Int64
    public let isFolder: Bool
    public let reason: String
    /// Inside the home folder, so Tidy may move it to the Trash. Items in
    /// /Users itself are shown for Finder only.
    public let canTrash: Bool
    public let identity: FileIdentity?
    public var picked: PickedFile { PickedFile(url: url, bytes: bytes, identity: identity) }
}

public struct StrayFinder: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    public func scan() async throws -> [StrayItem] {
        let fm = FileManager.default
        var out: [StrayItem] = []
        let ledger = FileSizer.Ledger()
        let validator = PathValidator(env: env, allowlist: [])
        func add(_ url: URL, reason: String) throws {
            try Task.checkCancellation()
            let m = FileSizer.measure(url, ledger: ledger)
            let isDir = PathPattern.isRealDirectory(url)
            let trashable = (try? validator.validate(url, context: .explorer)) != nil
            out.append(StrayItem(url: url, bytes: m.bytes, isFolder: isDir, reason: reason,
                                 canTrash: trashable, identity: FileIdentity.of(url)))
        }
        if env.isLive {
            let users = URL(fileURLWithPath: "/Users")
            for name in (try? fm.contentsOfDirectory(atPath: users.path)) ?? [] {
                if name.hasPrefix(".") || name == "Shared" || name == env.home.lastPathComponent { continue }
                let url = users.appendingPathComponent(name)
                // Another real account has a home with a Library folder.
                if fm.fileExists(atPath: url.appendingPathComponent("Library").path) { continue }
                try add(url, reason: "Sits in /Users next to the user accounts. It looks like it was saved in the wrong place.")
            }
        }
        let skip: Set<String> = [".DS_Store", ".localized", ".CFUserTextEncoding", ".Trash"]
        for name in (try? fm.contentsOfDirectory(atPath: env.home.path)) ?? [] {
            if name.hasPrefix(".") || skip.contains(name) { continue }
            let url = env.home.appendingPathComponent(name)
            if PathPattern.isRealDirectory(url) { continue }       // folders in home are normal
            try add(url, reason: "A loose file in your home folder. Home usually holds only folders.")
        }
        return out.sorted { $0.bytes > $1.bytes }
    }
}
