import AppKit
import TidyCore

/// The language of the whole app. macOS reads it when an app starts, so a
/// change takes effect after Tidy restarts.
enum AppLanguage {
    static func apply(_ language: GuideLanguage) {
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }

    static var current: String { Bundle.main.preferredLocalizations.first ?? "en" }

    @MainActor static func restart() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
            guard app != nil else { return }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}
