import Foundation

/// One thing that was not removed, and why.
public struct SkippedItem: Sendable, Identifiable, Hashable {
    public let id = UUID()
    public let title: String
    public let path: String
    public let reason: String
}

public struct CleanResult: Sendable {
    public let entry: HistoryEntry
    public let skipped: [SkippedItem]

    public var freedPermanently: Int64 { entry.freedPermanently }
    public var movedToTrash: Int64 { entry.movedToTrash }
    public var dryRun: Bool { entry.dryRun }
}

/// A file the user hand-picked in Large Files, Duplicates or Apps.
public struct PickedFile: Sendable, Hashable, Identifiable {
    public var id: URL { url }
    public let url: URL
    public let title: String
    public let bytes: Int64
    public let identity: FileIdentity?

    public init(url: URL, title: String? = nil, bytes: Int64, identity: FileIdentity?) {
        self.url = url
        self.title = title ?? url.lastPathComponent
        self.bytes = bytes
        self.identity = identity
    }
}

/// The only code in Tidy that removes files. Every item passes the
/// PathValidator and its rule's checks immediately before removal.
public struct Cleaner: Sendable {
    public let env: TidyEnvironment
    public let rules: [any JunkRule]
    public let history: HistoryStore

    public init(env: TidyEnvironment, rules: [any JunkRule] = RuleCatalog.all, history: HistoryStore) {
        self.env = env
        self.rules = rules
        self.history = history
    }

    // MARK: Junk (Smart Scan and the scheduled run)

    public func clean(_ items: [JunkItem], origin: CleanOrigin, settings: TidySettings,
                      processes: ProcessSnapshot? = nil, openFiles: OpenFilesSnapshot? = nil,
                      progress: @escaping @Sendable (Int, Int, String) -> Void = { _, _, _ in }) async -> CleanResult {
        let freshProcesses = processes ?? (env.isLive ? ProcessSnapshot.capture() : .empty)
        let freshOpen = openFiles ?? (env.isLive ? OpenFilesSnapshot.capture() : .empty)
        let ctx = ScanContext(env: env, settings: settings, processes: freshProcesses, openFiles: freshOpen)
        let validator = PathValidator(env: env,
                                      allowlist: rules.flatMap { $0.allowedRoots(env: env, settings: settings) },
                                      exclusions: settings.exclusionURLs)
        let before = env.isLive ? DiskInfo.read(volume: env.volume) : nil
        var done: [HistoryItem] = []
        var skipped: [SkippedItem] = []
        var freed: Int64 = 0
        var trashed: Int64 = 0

        for (index, item) in items.enumerated() {
            progress(index, items.count, item.title)
            func skip(_ reason: String) {
                skipped.append(SkippedItem(title: item.title, path: item.url.path, reason: reason))
            }
            if Task.isCancelled { skip("Cancelled"); continue }
            // Hard rules that no caller can override.
            if origin == .scheduled && item.tier != .safe { skip("Scheduled runs clean Safe items only"); continue }
            guard item.tier == .safe || item.tier == .review else { skip(PathViolation.tierNotAllowed.description); continue }
            if let reason = item.blockedReason { skip(reason); continue }
            guard settings.enabledCategories.contains(item.category) else { skip("Category is turned off"); continue }
            guard let rule = rules.first(where: { $0.id == item.ruleID }) else { skip("Unknown rule"); continue }

            // Re-validate right before deleting (safety rule 5).
            let target: URL
            do {
                target = try validator.validate(item.url, context: item.tier == .safe ? .safeClean : .reviewClean,
                                                expectedIdentity: item.identity)
            } catch {
                skip((error as? PathViolation)?.description ?? error.localizedDescription); continue
            }
            guard rule.stillMatches(target, ctx: ctx) else { skip("No longer matches its rule"); continue }
            let newest = rule.needsFreshAgeCheck ? FileSizer.measure(target).newestModification : item.newestModification
            if let reason = rule.blockReason(for: target, newestModification: newest, ctx: ctx) { skip(reason); continue }

            let mode = rule.deletionOverride ?? item.tier.deletionMode
            var record = HistoryItem(title: item.title, originalPath: target.path, trashPath: nil,
                                     mode: mode, bytes: item.allocatedSize, category: item.category)
            if settings.dryRun {
                done.append(record)
                if mode == .permanent { freed += item.allocatedSize } else { trashed += item.allocatedSize }
                continue
            }
            do {
                switch mode {
                case .permanent:
                    try FileManager.default.removeItem(at: target)
                    freed += item.allocatedSize
                case .trash:
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: target, resultingItemURL: &resulting)
                    record.trashPath = (resulting as URL?)?.path
                    trashed += item.allocatedSize
                case .never:
                    skip(PathViolation.tierNotAllowed.description); continue
                }
                done.append(record)
            } catch {
                skip(error.localizedDescription)
            }
        }
        progress(items.count, items.count, "")
        return await finish(origin: origin, dryRun: settings.dryRun, done: done, skipped: skipped,
                            freed: freed, trashed: trashed, before: before)
    }

    // MARK: Hand-picked files (Large Files, Duplicates, Apps): Trash only

    /// `extraCheck` runs right before each item is trashed (Duplicates uses
    /// it to confirm the copy being kept still exists).
    public func trash(_ files: [PickedFile], origin: CleanOrigin, context: DeletionContext,
                      settings: TidySettings,
                      extraCheck: @escaping @Sendable (URL) -> String? = { _ in nil },
                      progress: @escaping @Sendable (Int, Int, String) -> Void = { _, _, _ in }) async -> CleanResult {
        let validator = PathValidator(env: env, allowlist: [], exclusions: settings.exclusionURLs)
        let open = env.isLive ? OpenFilesSnapshot.capture() : .empty
        var done: [HistoryItem] = []
        var skipped: [SkippedItem] = []
        var trashed: Int64 = 0

        // Only these contexts are valid here; the safe/review contexts are
        // for rule-based cleaning and never reach this function.
        switch context {
        case .userPicked, .appRemoval: break
        case .safeClean, .reviewClean:
            let skippedAll = files.map { SkippedItem(title: $0.title, path: $0.url.path, reason: "Wrong context") }
            return await finish(origin: origin, dryRun: settings.dryRun, done: [], skipped: skippedAll,
                                freed: 0, trashed: 0, before: nil)
        }

        for (index, file) in files.enumerated() {
            progress(index, files.count, file.title)
            func skip(_ reason: String) { skipped.append(SkippedItem(title: file.title, path: file.url.path, reason: reason)) }
            if Task.isCancelled { skip("Cancelled"); continue }
            let target: URL
            do {
                target = try validator.validate(file.url, context: context, expectedIdentity: file.identity)
            } catch {
                skip((error as? PathViolation)?.description ?? error.localizedDescription); continue
            }
            if open.anyOpen(at: target) { skip("The file is open"); continue }
            if let reason = extraCheck(target) { skip(reason); continue }
            var record = HistoryItem(title: file.title, originalPath: target.path, trashPath: nil,
                                     mode: .trash, bytes: file.bytes, category: nil)
            if settings.dryRun {
                done.append(record); trashed += file.bytes; continue
            }
            do {
                var resulting: NSURL?
                try FileManager.default.trashItem(at: target, resultingItemURL: &resulting)
                record.trashPath = (resulting as URL?)?.path
                trashed += file.bytes
                done.append(record)
            } catch {
                skip(error.localizedDescription)
            }
        }
        progress(files.count, files.count, "")
        return await finish(origin: origin, dryRun: settings.dryRun, done: done, skipped: skipped,
                            freed: 0, trashed: trashed, before: nil)
    }

    private func finish(origin: CleanOrigin, dryRun: Bool, done: [HistoryItem], skipped: [SkippedItem],
                        freed: Int64, trashed: Int64, before: DiskInfo?) async -> CleanResult {
        var measured: Int64?
        if let before, !dryRun, let after = DiskInfo.read(volume: env.volume) {
            measured = after.freeNow - before.freeNow
        }
        let entry = HistoryEntry(date: Date(), origin: origin, dryRun: dryRun, items: done,
                                 freedPermanently: freed, movedToTrash: trashed,
                                 measuredFreeChange: measured, skippedCount: skipped.count)
        if !done.isEmpty || !skipped.isEmpty {
            try? await history.append(entry)
        }
        return CleanResult(entry: entry, skipped: skipped)
    }
}

/// The scheduled run: Safe categories only, then a notification by the app.
public struct AutoCleaner: Sendable {
    public let env: TidyEnvironment
    public let history: HistoryStore

    public init(env: TidyEnvironment, history: HistoryStore) {
        self.env = env
        self.history = history
    }

    public func run(settings: TidySettings) async throws -> CleanResult {
        let engine = ScanEngine(env: env)
        let report = try await engine.scan(settings: settings)
        let safe = report.items.filter { $0.tier == .safe && $0.isCleanable }
        return await Cleaner(env: env, history: history).clean(safe, origin: .scheduled, settings: settings)
    }
}
