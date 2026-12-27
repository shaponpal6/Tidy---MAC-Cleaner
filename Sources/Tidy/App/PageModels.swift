import AppKit
import SwiftUI
import TidyCore

// MARK: - App Data

@Observable
@MainActor
final class PerformanceModel {
    let env: TidyEnvironment
    private let sampler = SystemSampler()
    var snapshot: SystemSnapshot?
    var topCPU: [ProcessUsage] = []
    var topMemory: [ProcessUsage] = []
    var startup: [StartupItem] = []
    var smart = ""
    var message: String?
    var busy: String?
    private var loop: Task<Void, Never>?
    private var cpuHistory: [Double] = []
    var cpuTrend: [Double] { cpuHistory }

    init(env: TidyEnvironment) { self.env = env }

    func start() {
        guard loop == nil else { return }
        let sampler = self.sampler
        let env = self.env
        loop = Task { [weak self] in
            _ = sampler.sample()                       // first sample primes the CPU counters
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { break }
                let snap = sampler.sample()
                let procs = tick % 2 == 0 ? await Task.detached { ProcessLister.top() }.value : nil
                var items: [StartupItem]?, smart: String?
                if tick == 0 {
                    items = await Task.detached { StartupManager.list(env: env) }.value
                    smart = await Task.detached { DiskHealth.smartStatus() }.value
                }
                guard let self else { return }
                self.snapshot = snap
                if let busy = snap.cpu?.busy { self.cpuHistory.append(busy); self.cpuHistory = Array(self.cpuHistory.suffix(60)) }
                if let procs { self.topCPU = procs.byCPU; self.topMemory = procs.byMemory }
                if let items { self.startup = items }
                if let smart { self.smart = smart }
                tick += 1
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    func quit(_ process: ProcessUsage) {
        guard let path = process.appPath,
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == path }) else {
            message = String(localized: "\(process.name) is not an app Tidy can ask to quit. Use Activity Monitor for background processes.")
            return
        }
        // A normal quit request: the app can still ask you to save.
        app.terminate()
        message = String(localized: "Asked \(process.name) to quit. If it has unsaved work it will ask you first.")
    }

    func setStartup(_ item: StartupItem, enabled: Bool, model: AppModel) {
        if model.settings.dryRun { message = "Practice mode is on, so nothing was changed.".tr; return }
        let env = self.env
        Task { [weak self] in
            let out = await Task.detached { StartupManager.setEnabled(item, enabled: enabled, env: env) }.value
            guard let self else { return }
            self.startup = await Task.detached { StartupManager.list(env: env) }.value
            self.message = out.ok ? String(localized: "\(item.label) is now \(enabled ? "on" : "off"). It takes full effect at the next login.") : String(localized: "macOS reported: \(out.text.isEmpty ? "no details" : out.text)")
        }
    }

    func run(_ action: MaintenanceAction, model: AppModel) {
        guard busy == nil else { return }
        if model.settings.dryRun { message = String(localized: "Practice mode is on, so “\(action.title)” was not run."); return }
        busy = action.id
        if action.needsAdmin {
            guard let script = MaintenanceRunner.adminScript(for: action) else { busy = nil; return }
            let outcome = AdminRunner.run(script: script, ids: [action.id])
            busy = nil
            if outcome.cancelled { message = "Cancelled.".tr }
            else if let error = outcome.error { message = String(localized: "macOS could not run it: \(error)") }
            else { message = outcome.succeeded.contains(action.id) ? String(localized: "Done: \(action.title).") : "It did not finish. macOS may have blocked it.".tr }
        } else {
            Task { [weak self] in
                let out = await Task.detached { MaintenanceRunner.run(action) }.value
                self?.busy = nil
                self?.message = out.ok ? String(localized: "Done: \(action.title).") : String(localized: "It did not finish: \(out.text.suffix(200))")
            }
        }
    }
}

// MARK: - Monitor

@Observable
@MainActor
final class MonitorModel {
    let env: TidyEnvironment
    private let sampler = SystemSampler()
    var live: SystemSnapshot?
    private var loop: Task<Void, Never>?
    private var highPressureChecks = 0
    private var lastShown: [MonitorAlert: Date] = [:]
    init(env: TidyEnvironment) { self.env = env }

    /// Runs for the life of the app (the menu bar keeps it alive).
    func start(model: AppModel) {
        guard loop == nil else { return }
        let sampler = self.sampler
        loop = Task { [weak self] in
            _ = sampler.sample()
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(model.settings.menuBarLiveStats ? 3 : 120))
                guard let self else { return }
                self.live = sampler.sample()
                tick += 1
                if tick % 40 == 0 || tick == 1 { self.checkAlerts(model: model) }   // about every 2 minutes, or 80 at the slow rate
            }
        }
    }

    private func checkAlerts(model: AppModel) {
        guard model.settings.alertsEnabled, model.settings.notificationsEnabled, let live else { return }
        let level = live.memory?.pressureLevel ?? 1
        highPressureChecks = level >= 2 ? highPressureChecks + 1 : 0
        let samples = model.freeSpaceSamples
        let yesterday = samples.last(where: { $0.day < Calendar.current.startOfDay(for: Date()) })?.available
        let input = AlertInput(memoryPressureLevel: level, consecutiveHighPressureChecks: highPressureChecks,
                               thermalSerious: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
                               uptime: live.uptime, availableNow: model.disk?.available, available24hAgo: yesterday)
        let now = Date()
        for alert in AlertPolicy.decide(input, lastShown: lastShown, now: now) {
            lastShown[alert] = now
            Notifier.post(title: alert.title, body: AlertPolicy.body(for: alert, input: input))
        }
    }
}

// MARK: - License

@Observable
@MainActor
final class LicenseModel {
    private let store: LicenseStore
    var state: LicenseState
    var entry = ""
    var message: String?

    init(env: TidyEnvironment) {
        store = LicenseStore(env: env)
        state = store.state()
        CleanGate.set(locked: state == .trialEnded)
    }

    /// Re-reads the license and trial (called when the app becomes active).
    func refresh() {
        state = store.state()
        CleanGate.set(locked: state == .trialEnded)
    }

    var isLocked: Bool { state == .trialEnded }

    func activate() {
        do {
            let p = try store.activate(entry)
            state = .licensed(p); entry = ""; CleanGate.set(locked: false)
            message = String(localized: "Thank you, \(p.name). Tidy is activated.")
        } catch { message = (error as? LicenseError)?.description ?? error.localizedDescription }
    }

    func deactivate() { store.deactivate(); refresh(); message = "License removed from this Mac.".tr }

    var summary: String {
        switch state {
        case .licensed(let p): String(localized: "Licensed to \(p.name) (\(p.email))") + (p.expires.map { String(localized: ", until \($0.formatted(date: .abbreviated, time: .omitted))") } ?? "")
        case .trial(let d): String(localized: "Free trial: \(d) day\(plural(d)) left")
        case .trialEnded: "Free trial ended".tr
        }
    }
}
