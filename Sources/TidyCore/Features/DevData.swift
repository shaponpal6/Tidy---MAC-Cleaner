import Foundation

/// Logs and data that databases and developer tools pile up. Display and
/// tracking only: nothing here is ever removed by Tidy, because a database's
/// own files break it when deleted by hand.
public struct DevDataItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let bytes: Int64
    /// Bytes gained or lost since the earlier measurement; nil the first time.
    public var change: Int64?
    public var since: Date?
    public let advice: String
    /// The tool's own safe way to free space, to copy into Terminal.
    public let command: String?
}

public struct DevDataSample: Codable, Sendable {
    public let date: Date
    public let bytes: [String: Int64]
}

public struct DevDataTracker {
    struct Source {
        let id: String
        let title: String
        let path: String
        let advice: String
        var command: String? = nil
        /// Only files whose names pass this test are counted.
        var files: (@Sendable (String) -> Bool)? = nil
    }

    private let env: TidyEnvironment
    private let systemRoot: URL
    private var file: URL { env.supportDirectory.appendingPathComponent("devdata.json") }

    public init(env: TidyEnvironment) {
        self.env = env
        systemRoot = env.isLive ? URL(fileURLWithPath: "/") : env.home.appendingPathComponent("_system")
    }

    static func isBinaryLog(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        let stem = name[..<dot].lowercased(), number = name[name.index(after: dot)...]
        return (stem == "binlog" || stem.hasSuffix("-bin")) && number.count >= 6 && number.allSatisfy(\.isNumber)
    }

    private static let databaseAdvice = "This is the database itself. Remove old databases from inside the program, never by deleting files."
    private static let binlogAdvice = "A history of changes used for recovery and copying. Safe to shorten with the command, unless another server copies from this one."
    private static let purge = "mysql -u root -p -e \"PURGE BINARY LOGS BEFORE NOW() - INTERVAL 3 DAY;\""

    private func sources() -> [Source] {
        var list: [Source] = []
        // Homebrew on Apple silicon and on Intel keeps data in different places.
        for (suffix, prefix) in [("", "opt/homebrew/var"), (".intel", "usr/local/var")] {
            list.append(Source(id: "mysql.binlog\(suffix)", title: "MySQL change logs", path: "\(prefix)/mysql",
                               advice: Self.binlogAdvice, command: Self.purge, files: { Self.isBinaryLog($0) }))
            list.append(Source(id: "mysql.data\(suffix)", title: "MySQL databases", path: "\(prefix)/mysql",
                               advice: Self.databaseAdvice, files: { !Self.isBinaryLog($0) }))
            let names = (try? FileManager.default.contentsOfDirectory(atPath: systemRoot.appendingPathComponent(prefix).path)) ?? []
            for name in names.sorted() where name.hasPrefix("postgres") || name.hasPrefix("mongodb") {
                list.append(Source(id: "db.\(name)\(suffix)",
                                   title: name.hasPrefix("postgres") ? "PostgreSQL databases" : "MongoDB databases",
                                   path: "\(prefix)/\(name)", advice: Self.databaseAdvice))
            }
            list.append(Source(id: "redis\(suffix)", title: "Redis data", path: "\(prefix)/db/redis", advice: Self.databaseAdvice))
            list.append(Source(id: "brew.logs\(suffix)", title: "Server logs (Homebrew)", path: "\(prefix)/log",
                               advice: "Activity records of servers started with Homebrew. Safe to empty while the server is stopped."))
        }
        let support = "~/Library/Application Support"
        list += [
            Source(id: "postgres.app", title: "PostgreSQL databases", path: "\(support)/Postgres", advice: Self.databaseAdvice),
            Source(id: "local.sites", title: "Local (WordPress) databases", path: "\(support)/Local/run",
                   advice: "Databases of your Local sites. Delete a site inside Local to free its space."),
            Source(id: "xampp", title: "XAMPP databases", path: "Applications/XAMPP/xamppfiles/var", advice: Self.databaseAdvice),
            Source(id: "mamp", title: "MAMP databases", path: "Applications/MAMP/db", advice: Self.databaseAdvice),
            Source(id: "docker", title: "Docker disk", path: "~/Library/Containers/com.docker.docker/Data",
                   advice: "Images, containers and volumes live in one large file. Never delete it by hand.",
                   command: "docker system df"),
            Source(id: "ollama", title: "Ollama AI models", path: "~/.ollama/models",
                   advice: "Downloaded AI models. Remove the ones you do not use.", command: "ollama list"),
            Source(id: "pm2", title: "PM2 server logs", path: "~/.pm2/logs",
                   advice: "Output of your Node servers. Safe to empty with the command.", command: "pm2 flush"),
            Source(id: "npm.logs", title: "npm logs", path: "~/.npm/_logs", advice: "Records of past npm runs. Deep Scan can remove them."),
            Source(id: "gradle.daemon", title: "Gradle helper logs", path: "~/.gradle/daemon",
                   advice: "Logs written by the Android build helper. Stop the helper before removing old ones.")
        ]
        return list
    }

    private func url(_ path: String) -> URL {
        path.hasPrefix("~/") ? env.home.appendingPathComponent(String(path.dropFirst(2))) : systemRoot.appendingPathComponent(path)
    }

    private func size(_ folder: URL, files: (@Sendable (String) -> Bool)?) -> Int64 {
        guard FileManager.default.fileExists(atPath: folder.path) else { return 0 }
        guard let files else { return FileSizer.measure(folder).bytes }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter(files).reduce(0) { $0 + FileSizer.measure(folder.appendingPathComponent($1)).bytes }
    }

    private func history() -> [DevDataSample] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder.tidy.decode([DevDataSample].self, from: data)) ?? []
    }

    /// Measures everything, compares with the last measurement at least ten
    /// minutes old, and remembers the result. Slow: call off the main thread.
    public func measure(now: Date = Date(), minimumBytes: Int64 = 5_000_000) -> [DevDataItem] {
        var items: [DevDataItem] = []
        var sizes: [String: Int64] = [:]
        for source in sources() {
            let folder = url(source.path)
            let bytes = size(folder, files: source.files)
            sizes[source.id] = bytes
            guard bytes >= minimumBytes else { continue }
            items.append(DevDataItem(id: source.id, title: source.title, url: folder, bytes: bytes,
                                     advice: source.advice, command: source.command))
        }
        var samples = history()
        samples.removeAll { abs($0.date.timeIntervalSince(now)) < 600 }
        if let earlier = samples.last {
            for i in items.indices {
                guard let before = earlier.bytes[items[i].id] else { continue }
                items[i].change = items[i].bytes - before
                items[i].since = earlier.date
            }
        }
        samples.append(DevDataSample(date: now, bytes: sizes))
        try? FileManager.default.createDirectory(at: env.supportDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder.tidy.encode(Array(samples.suffix(60))) { try? data.write(to: file, options: .atomic) }
        return items.sorted { $0.bytes > $1.bytes }
    }
}
