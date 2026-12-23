import Foundation

/// A large folder Tidy will not remove by itself, with plain advice. This
/// accounts for the space a scan leaves out. It only measures.
public struct BigPlace: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let title: String
    public let advice: String
    public let bytes: Int64
}

public enum BigPlaces {
    static let known: [(String, String, String)] = [
        ("Library/Application Support/Local/run", "Your Local websites and databases",
         "This is real website data. Delete sites you no longer need inside the Local app."),
        ("Library/Application Support/Local/lightning-services", "Local's server programs",
         "Versions your sites use. Remove unused ones inside the Local app."),
        ("Library/Group Containers/group.net.whatsapp.WhatsApp.shared", "WhatsApp photos, videos and messages",
         "Clear it inside WhatsApp: Settings, then Storage and data, then Manage storage."),
        ("Library/Messages", "Messages and their attachments", "Delete large attachments inside the Messages app."),
        ("Library/Android", "Android building tools", "Remove old versions in Android Studio's SDK Manager or Developer Extras."),
        ("Library/Developer", "Apple building tools", "Needed for making apps. Remove what you do not use in Xcode's settings."),
        (".local/share/claude", "Claude Code program files", "Old versions are cleared by Claude itself.")
    ]

    /// Home folders that have their own page or must not be measured as a whole.
    static let skippedHome: Set<String> = ["Library", ".Trash", "Applications"]

    public static func measure(env: TidyEnvironment, minimumBytes: Int64 = 500_000_000) -> [BigPlace] {
        var result: [BigPlace] = []
        func add(_ url: URL, _ title: String, _ advice: String) {
            if Task.isCancelled || !FileManager.default.fileExists(atPath: url.path) { return }
            let bytes = FileSizer.measure(url).bytes
            if bytes >= minimumBytes { result.append(BigPlace(url: url, title: title, advice: advice, bytes: bytes)) }
        }
        for (path, title, advice) in known { add(env.homePath(path), title, advice) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: env.home.path)) ?? []
        for name in names.sorted() where !skippedHome.contains(name) {
            let url = env.homePath(name)
            guard PathPattern.isRealDirectory(url) else { continue }
            if name.hasPrefix(".") {
                add(url, "Hidden tool folder: \(name)", "Kept by a programming tool. The safe parts are in the scan list above.")
            } else {
                add(url, "Your folder: \(name)",
                    name == "Downloads" ? "Go through it on the Downloads page."
                        : "Your own files and projects. Big Files lists the large ones and rebuildable libraries.")
            }
        }
        return result.sorted { $0.bytes > $1.bytes }
    }
}
