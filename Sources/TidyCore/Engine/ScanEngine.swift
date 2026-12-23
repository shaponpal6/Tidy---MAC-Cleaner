import Foundation

/// Live progress while a scan runs.
public enum ScanEvent: Sendable {
    case ruleStarted(title: String, category: CategoryID)
    case currentPath(String)
    case found(JunkItem)
    case folderRequest(FolderRequest)
}

/// Regular Scan lists only things apps rebuild by themselves (caches, logs,
/// temporary files). Advanced Scan digs much deeper and also lists
/// build output and leftovers; none of it is ticked for you.
public enum ScanMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case regular, advanced
    public var id: String { rawValue }
    public var displayName: String { self == .regular ? "Quick Scan".tr : "Deep Scan".tr }

    /// Categories that only an Advanced Scan looks at.
    static let advancedOnlyCategories: Set<CategoryID> = [.projects, .leftovers, .iosDevices]

    func includes(_ rule: any JunkRule) -> Bool {
        switch self {
        case .advanced: return true
        case .regular: return !rule.advancedOnly && !ScanMode.advancedOnlyCategories.contains(rule.category)
        }
    }
}

/// Runs the junk rules. Shown-only items (running app, open file, too new)
/// are reported with a reason and can never be cleaned.
public struct ScanEngine: Sendable {
    public let env: TidyEnvironment
    public let rules: [any JunkRule]

    public init(env: TidyEnvironment, rules: [any JunkRule] = RuleCatalog.all) {
        self.env = env
        self.rules = rules
    }

    /// Process and open-file snapshots of the real Mac, or empty in tests.
    public func liveSnapshots() -> (ProcessSnapshot, OpenFilesSnapshot) {
        guard env.isLive else { return (.empty, .empty) }
        return (ProcessSnapshot.capture(), OpenFilesSnapshot.capture())
    }

    public func scan(settings: TidySettings,
                     categories: Set<CategoryID>? = nil,
                     mode: ScanMode = .regular,
                     processes: ProcessSnapshot? = nil,
                     openFiles: OpenFilesSnapshot? = nil,
                     now: Date = Date(),
                     onEvent: @escaping @Sendable (ScanEvent) -> Void = { _ in }) async throws -> ScanReport {
        let started = Date()
        let live = liveSnapshots()
        let ctx = ScanContext(env: env, settings: settings,
                              processes: processes ?? live.0,
                              openFiles: openFiles ?? live.1,
                              now: now)
        let wanted = (categories ?? settings.enabledCategories).intersection(settings.enabledCategories)
        let exclusions = settings.exclusionURLs
        let ledger = FileSizer.Ledger()
        var items: [JunkItem] = []
        var requests: [FolderRequest] = []
        var unreadable: [String] = []

        for rule in rules where wanted.contains(rule.category) && mode.includes(rule) {
            try Task.checkCancellation()
            onEvent(.ruleStarted(title: rule.title, category: rule.category))
            let output: RuleOutput
            do {
                output = try rule.candidates(ctx)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                unreadable.append(rule.title)
                continue
            }
            if let request = output.folderRequest {
                requests.append(request)
                onEvent(.folderRequest(request))
            }
            for candidate in output.candidates {
                try Task.checkCancellation()
                if exclusions.contains(where: { candidate.url.isSameOrDescendant(of: $0) || $0.isStrictDescendant(of: candidate.url) }) {
                    continue
                }
                ctx.claimed.add(candidate.url)
                onEvent(.currentPath(prettyParent(candidate.url, env) + "/" + candidate.url.lastPathComponent))
                let measurement = FileSizer.measure(candidate.url, ledger: ledger)
                if Task.isCancelled { throw CancellationError() }
                guard measurement.bytes > 0 else { continue }
                let tier = rule.tier(for: candidate.url, size: measurement.bytes)
                let ruleReason = candidate.blockedReason == nil
                    ? rule.blockReason(for: candidate.url, newestModification: measurement.newestModification, ctx: ctx)
                    : nil
                let reason = candidate.blockedReason
                    ?? ruleReason
                    ?? preflight(candidate.url, rule: rule, tier: tier, settings: settings)
                let owner = ruleReason == nil ? nil : rule.blockingApp(for: candidate.url, ctx: ctx)
                let item = JunkItem(
                    url: candidate.url, ruleID: rule.id, category: rule.category, tier: tier,
                    title: candidate.title, subtitle: candidate.subtitle.isEmpty ? rule.title : candidate.subtitle,
                    allocatedSize: measurement.bytes, fileCount: measurement.fileCount,
                    newestModification: measurement.newestModification, explanation: rule.explanation,
                    identity: FileIdentity.of(candidate.url), mode: rule.deletionOverride,
                    blockedReason: reason, blockedOwner: owner)
                items.append(item)
                onEvent(.found(item))
            }
        }
        if env.isLive && !FullDiskAccess.isGranted() {
            unreadable.append(contentsOf: FullDiskAccess.missingAreas)
        }
        return ScanReport(items: items.sorted { $0.allocatedSize > $1.allocatedSize },
                          folderRequests: requests, unreadableLocations: unreadable,
                          startedAt: started, finishedAt: Date())
    }

    /// The validator is asked at scan time too, so anything it would refuse
    /// is shown as blocked rather than offered.
    private func preflight(_ url: URL, rule: any JunkRule, tier: Tier, settings: TidySettings) -> String? {
        let validator = PathValidator(env: env, allowlist: rule.allowedRoots(env: env, settings: settings),
                                      exclusions: settings.exclusionURLs)
        do {
            try validator.validate(url, context: tier == .safe ? .safeClean : .reviewClean)
            return nil
        } catch let violation as PathViolation {
            return violation.description
        } catch {
            return error.localizedDescription
        }
    }
}

/// Detects Full Disk Access, and names what a scan misses without it.
public enum FullDiskAccess {
    public static func isGranted() -> Bool {
        // Readable only with Full Disk Access.
        let probes = ["/Library/Application Support/com.apple.TCC/TCC.db",
                      NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
                      NSHomeDirectory() + "/Library/Containers/com.apple.stocks"]
        for probe in probes {
            let fd = open(probe, O_RDONLY)
            if fd >= 0 { close(fd); return true }
            if FileManager.default.fileExists(atPath: probe),
               (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil { return true }
        }
        return false
    }

    /// Parts of the scan that macOS hides without Full Disk Access.
    public static let missingAreas = [
        "Trash (~/.Trash)",
        "Safari cache",
        "Caches of App Store apps (~/Library/Containers)",
        "Mail attachments",
        "iPhone and iPad backups",
        "Mail and Messages sizes in the Guide"
    ]

    /// Opens System Settings at Privacy & Security → Full Disk Access.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
