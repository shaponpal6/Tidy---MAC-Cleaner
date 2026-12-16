import AppKit
import Foundation
import TidyCore
import UserNotifications

/// Runs inside the app (the menu bar keeps it alive). Every ~30 minutes it
/// records free space, warns about low space, and runs the automatic clean
/// when the policy says so. The automatic clean only ever removes Safe items.
@MainActor
final class Scheduler {
    private let model: AppModel
    private let activity = NSBackgroundActivityScheduler(identifier: "local.tidy.Tidy.autoclean")
    private var running = false
    private var started = false
    private let lowSpaceWarningKey = "lastLowSpaceWarning"

    init(model: AppModel) { self.model = model }

    func start() {
        guard !started else { return }
        started = true
        activity.repeats = true
        activity.interval = 30 * 60
        activity.tolerance = 10 * 60
        activity.qualityOfService = .utility
        activity.schedule { [weak self] completion in
            Task { @MainActor in
                await self?.tick()
                completion(.finished)
            }
        }
        Task { await tick() }
    }

    func tick() async {
        guard !running else { return }
        running = true
        defer { running = false }

        await model.refreshDisk()
        guard let disk = model.disk else { return }
        warnIfLow(disk)

        let settings = model.settings
        guard model.phase != .scanning, model.phase != .cleaning,
              let reason = AutoCleanPolicy.decide(settings: settings, now: Date(), availableBytes: disk.available)
        else { return }

        let cleaner = AutoCleaner(env: model.env, history: model.history)
        do {
            let result = try await Task.detached(priority: .utility) {
                try await cleaner.run(settings: settings)
            }.value
            model.settings.lastAutoClean = Date()
            await model.loadHistory()
            await model.refreshDisk()
            if settings.notificationsEnabled, !result.entry.items.isEmpty {
                Notifier.post(title: Self.title(for: reason, dryRun: result.dryRun),
                              body: Self.body(for: result))
            }
        } catch {
            NSLog("Tidy: automatic clean failed: \(error.localizedDescription)")
        }
    }

    private func warnIfLow(_ disk: DiskInfo) {
        let settings = model.settings
        let threshold = settings.lowSpaceThresholdBytes
        guard settings.notificationsEnabled, disk.available < threshold else { return }
        let last = UserDefaults.standard.object(forKey: lowSpaceWarningKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 12 * 3600 else { return }
        UserDefaults.standard.set(Date(), forKey: lowSpaceWarningKey)
        Notifier.post(title: "Your Mac is low on space",
                      body: "\(ByteFormat.string(disk.available)) free. Open Tidy to see what can go.")
    }

    static func title(for reason: AutoCleanPolicy.Trigger, dryRun: Bool) -> String {
        let prefix = dryRun ? "Dry run: " : ""
        switch reason {
        case .weekly: return prefix + "Weekly clean finished"
        case .lowSpace: return prefix + "Low space clean finished"
        }
    }

    static func body(for result: CleanResult) -> String {
        if result.dryRun {
            return "Would free \(ByteFormat.string(result.freedPermanently)). Nothing was deleted."
        }
        var parts = ["Freed \(ByteFormat.string(result.freedPermanently)) for good."]
        if result.movedToTrash > 0 {
            parts.append("Moved \(ByteFormat.string(result.movedToTrash)) to the Trash.")
        }
        return parts.joined(separator: " ")
    }
}

enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
