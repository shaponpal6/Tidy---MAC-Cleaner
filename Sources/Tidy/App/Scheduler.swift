import AppKit
import Foundation
import TidyCore
import UserNotifications

/// Runs inside the app (the menu bar keeps it alive). Every ~30 minutes it
/// records free space and, only if the user turned reminders on, posts a
/// notification suggesting a scan. It never scans and never deletes:
/// every clean in Tidy starts from the user's own click and confirmation.
@MainActor
final class Scheduler {
    private let model: AppModel
    private let activity = NSBackgroundActivityScheduler(identifier: "local.tidy.Tidy.reminders")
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
        guard settings.notificationsEnabled,
              let reason = ReminderPolicy.decide(settings: settings, now: Date(), availableBytes: disk.available)
        else { return }
        model.settings.lastReminder = Date()
        Notifier.post(title: Self.title(for: reason),
                      body: "Open Tidy and press Scan to see what can go. Nothing is removed until you confirm.".tr)
    }

    private func warnIfLow(_ disk: DiskInfo) {
        let settings = model.settings
        let threshold = settings.lowSpaceThresholdBytes
        guard settings.notificationsEnabled, disk.available < threshold else { return }
        let last = UserDefaults.standard.object(forKey: lowSpaceWarningKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 12 * 3600 else { return }
        UserDefaults.standard.set(Date(), forKey: lowSpaceWarningKey)
        Notifier.post(title: "Your Mac is low on space".tr,
                      body: String(localized: "\(ByteFormat.string(disk.available)) free. Open Tidy to see what can go."))
    }

    static func title(for reason: ReminderPolicy.Reason) -> String {
        switch reason {
        case .weekly: return "Time for a Tidy scan".tr
        case .lowSpace: return "Free space is low".tr
        }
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
