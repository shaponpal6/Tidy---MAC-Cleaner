import Foundation

/// Everyday wording for what Tidy finds. The engine keeps its technical rule
/// IDs and names; every screen shows these plain ones instead.
public enum PlainLanguage {
    public struct Entry: Sendable { public let title: String; public let why: String }

    // MARK: Rules

    static let rules: [String: Entry] = [
        "general.logs": .init(title: "Old activity logs", why: "Notes apps wrote while running. Not needed."),
        "general.crashReports": .init(title: "Old error reports", why: "Reports from apps that closed unexpectedly."),
        "general.incompleteDownloads": .init(title: "Unfinished downloads", why: "Downloads that stopped halfway and never finished."),
        "general.installers": .init(title: "Old installer files", why: "Setup files for apps you have already installed."),
        "general.oldTemp": .init(title: "Old temporary files", why: "Scratch files apps left behind."),
        "general.oldTempCaches": .init(title: "Old app scratch data", why: "Temporary data from apps you have not used for a while."),
        "general.trash": .init(title: "Trash", why: "Files you already deleted. Emptying the Trash frees the space."),
        "deep.caches": .init(title: "App-made files", why: "Files the app creates by itself. It makes them again when needed."),
        "deep.claudeVM": .init(title: "Claude's virtual computer", why: "Downloads again when needed. Files saved only inside it are lost."),
        "deep.gradleJDKs": .init(title: "Java kits (Android building)", why: "Downloaded again the next time you build."),
        "general.userCaches": .init(title: "App temporary files", why: "Speed-up copies apps keep. They rebuild themselves."),
        "xcode.derivedData": .init(title: "App-building leftovers (Xcode)", why: "Temporary files Xcode made while building apps."),
        "xcode.deviceSupport": .init(title: "iPhone connection files (Xcode)", why: "Files saved for each iPhone you plugged into this Mac."),
        "xcode.caches": .init(title: "Xcode temporary files", why: "Speed-up copies Xcode rebuilds when needed."),
        "xcode.archives": .init(title: "Saved app builds (Xcode)", why: "Old versions of apps you built. Keep any you may still publish."),
        "xcode.unavailableSimulators": .init(title: "Unused practice iPhones", why: "Virtual iPhones for old iOS versions that no longer work."),
        "android.gradle": .init(title: "Android building downloads (Gradle)", why: "Libraries downloaded for Android apps. Downloaded again when needed."),
        "js.npm": .init(title: "Website tool downloads (npm)", why: "Downloaded packages kept for faster installs."),
        "js.yarn": .init(title: "Website tool downloads (Yarn)", why: "Downloaded packages kept for faster installs."),
        "js.pnpm": .init(title: "Website tool downloads (pnpm)", why: "Downloaded packages kept for faster installs."),
        "js.metro": .init(title: "React Native temporary files", why: "Scratch files from building mobile apps."),
        "js.expo": .init(title: "Expo temporary files", why: "Scratch files from building mobile apps."),
        "js.easTemp": .init(title: "Expo cloud-build files", why: "Temporary files from app builds."),
        "android.avd": .init(title: "Virtual Android phones", why: "Practice phones for testing apps. Each takes several GB."),
        "android.oldSDK": .init(title: "Old Android build tools", why: "Older versions you probably no longer use."),
        "android.systemImages": .init(title: "Android practice-phone system files", why: "Large files for virtual Android phones."),
        "android.gradleWrapper": .init(title: "Older Gradle versions", why: "Previous versions of an Android build tool."),
        "android.studioCaches": .init(title: "Android Studio temporary files", why: "Speed-up copies and logs. They rebuild."),
        "js.nodeGyp": .init(title: "Native build helpers", why: "Small files used when building some tools."),
        "js.bun": .init(title: "Bun downloads", why: "Downloaded packages kept for faster installs."),
        "js.cypress": .init(title: "Older testing browsers (Cypress)", why: "Previous versions of a website-testing tool."),
        "dev.homebrew": .init(title: "Homebrew downloads", why: "Installers Homebrew kept after installing tools."),
        "dev.pip": .init(title: "Python package downloads", why: "Downloaded packages kept for faster installs."),
        "dev.cocoapods": .init(title: "CocoaPods downloads", why: "Libraries downloaded for iPhone app projects."),
        "dev.swiftpm": .init(title: "Swift package downloads", why: "Libraries downloaded for Apple app projects."),
        "dev.playwright": .init(title: "Website-testing browsers", why: "Browsers downloaded for automatic testing."),
        "dev.aiModels": .init(title: "Downloaded AI models", why: "Large AI files saved on your Mac. Download them again if you need them."),
        "dev.xdgCache": .init(title: "Command-line tool temporary files", why: "Speed-up copies tools keep. They rebuild."),
        "dev.cargo": .init(title: "Rust package downloads", why: "Downloaded packages kept for faster builds."),
        "dev.maven": .init(title: "Java package downloads", why: "Libraries downloaded for Java projects."),
        "dev.composer": .init(title: "PHP package downloads", why: "Downloaded packages kept for faster installs."),
        "dev.wpcli": .init(title: "WordPress tool temporary files", why: "Speed-up copies. They rebuild."),
        "dev.conda": .init(title: "Python (Conda) downloads", why: "Downloaded packages kept for faster installs."),
        "dev.pubCache": .init(title: "Flutter and Dart packages", why: "Libraries downloaded for Flutter apps."),
        "dev.jetbrains": .init(title: "JetBrains editor temporary files", why: "Speed-up copies and logs. They rebuild."),
        "dev.vscodeWorkspaces": .init(title: "VS Code data of old projects", why: "Settings VS Code kept for projects you no longer open."),
        "media.spotify": .init(title: "Spotify offline music copies", why: "Songs saved for offline play. Downloaded again when needed."),
        "chat.telegram.media": .init(title: "Telegram saved media", why: "Photos and videos Telegram keeps. Reloaded from the cloud."),
        "chat.zoom": .init(title: "Zoom temporary files", why: "Speed-up copies. They rebuild."),
        "chat.whatsapp": .init(title: "WhatsApp temporary files", why: "Speed-up copies. They rebuild."),
        "browser.safari": .init(title: "Safari temporary files", why: "Saved website pieces. Your logins and history stay."),
        "browser.chromeCaches": .init(title: "Chrome-type browser temporary files", why: "Saved website pieces. Your logins and history stay."),
        "browser.firefox": .init(title: "Firefox temporary files", why: "Saved website pieces. Your logins and history stay."),
        "video.adobeMediaCache": .init(title: "Premiere / After Effects preview files", why: "Previews Adobe rebuilds when you open a project."),
        "video.capcutCache": .init(title: "CapCut temporary files", why: "Speed-up copies. They rebuild."),
        "video.davinciCacheClip": .init(title: "DaVinci Resolve preview files", why: "Rendered previews. Rebuilt when needed."),
        "video.finalCutCache": .init(title: "Final Cut Pro preview files", why: "Rendered previews. Rebuilt when needed."),
        "photo.photoshopTemp": .init(title: "Photoshop scratch files", why: "Temporary working files."),
        "photo.lightroomPreviews": .init(title: "Lightroom preview pictures", why: "Small copies of your photos. Rebuilt when needed."),
        "ios.softwareUpdates": .init(title: "Downloaded iPhone and iPad updates", why: "Update files you can download again."),
        "ios.backups": .init(title: "iPhone and iPad backups", why: "Full copies of your devices. Only remove ones you no longer need."),
        "mail.downloads": .init(title: "Mail attachment copies", why: "Copies Mail saved when you opened attachments. The emails keep the originals."),
        "appCaches.crashpad": .init(title: "App error records", why: "Records of app crashes."),
        "appCaches.savedState": .init(title: "Remembered window positions", why: "Where app windows were. Apps just open in default places."),
        "appCaches.steam": .init(title: "Steam temporary files", why: "Speed-up copies. They rebuild."),
        "appCaches.adobe": .init(title: "Adobe temporary files", why: "Speed-up copies. They rebuild."),
        "appCaches.containers": .init(title: "App temporary files", why: "Speed-up copies apps keep. They rebuild."),
        "appCaches.electron": .init(title: "App temporary files", why: "Speed-up copies apps keep. They rebuild."),
        "leftovers.removedApps": .init(title: "Leftovers of deleted apps", why: "Files still on your Mac from apps you removed."),
        "projects.buildArtifacts": .init(title: "Old project files", why: "Rebuilt automatically when you open the project again.")
    ]

    // MARK: Folder names inside projects and app data

    static let folders: [String: Entry] = [
        "node_modules": .init(title: "Website libraries", why: "Downloaded building blocks of a website project. Restored with one command when you work on it again."),
        "vendor": .init(title: "Downloaded libraries (PHP)", why: "Downloaded building blocks of a PHP project."),
        "Pods": .init(title: "Downloaded libraries (iPhone app)", why: "Downloaded building blocks of an iPhone app project."),
        "target": .init(title: "Program build output", why: "Files made when building the program. Rebuilt when needed."),
        "build": .init(title: "Build output", why: "Files made when building the project. Rebuilt when needed."),
        "dist": .init(title: "Finished build output", why: "Files made when building the project. Rebuilt when needed."),
        ".build": .init(title: "Swift build output", why: "Files made when building. Rebuilt when needed."),
        ".next": .init(title: "Website build output", why: "Files made when building a website. Rebuilt when needed."),
        ".nuxt": .init(title: "Website build output", why: "Files made when building a website. Rebuilt when needed."),
        ".gradle": .init(title: "Android build files", why: "Rebuilt when you build the project."),
        ".dart_tool": .init(title: "Flutter build files", why: "Rebuilt when you open the project."),
        ".venv": .init(title: "Python project libraries", why: "Downloaded building blocks of a Python project."),
        "venv": .init(title: "Python project libraries", why: "Downloaded building blocks of a Python project."),
        "DerivedData": .init(title: "App-building leftovers", why: "Rebuilt when needed."),
        "__pycache__": .init(title: "Python speed-up files", why: "Rebuilt automatically.")
    ]

    // MARK: Lookups

    public static func entry(forRule id: String) -> Entry? { rules[id] }

    public static func folder(_ name: String) -> Entry? { folders[name] }

    /// Name for a folder or bundle-style id shown to people: "com.foo.bar" → "Bar".
    public static func appName(_ raw: String) -> String {
        let lower = raw.lowercased()
        let parts = raw.split(separator: ".")
        guard parts.count >= 3, ["com", "org", "net", "io", "app", "co", "dev", "me", "ai"].contains(parts[0].lowercased()) else { return raw }
        _ = lower
        let known: [String: String] = ["google": "Google", "spotify": "Spotify", "microsoft": "Microsoft", "adobe": "Adobe", "slack": "Slack", "discord": "Discord"]
        let words = parts.dropFirst().filter { !["client", "mac", "macos", "desktop", "app", "helper", "agent"].contains($0.lowercased()) }
        let last = words.last.map(String.init) ?? String(parts.last!)
        if let k = known[last.lowercased()] { return k }
        return last.prefix(1).uppercased() + last.dropFirst()
    }

    /// Plain name for a ~/Library sub-folder.
    public static func location(_ library: String) -> String {
        switch library {
        case "Application Support": "Saved app data".tr
        case "Caches": "Temporary files".tr
        case "Containers", "Group Containers".tr: "App storage".tr
        case "Logs": "Activity logs".tr
        case "Developer": "Developer files".tr
        case "WebKit", "HTTPStorages".tr: "Website data".tr
        case "Application Scripts": "App helpers".tr
        case "Android": "Android files".tr
        default: library
        }
    }

    public static func tidySuffix(_ title: String) -> String {
        for (old, new) in [(" offline site data", " saved offline website data"), (" offline media", " downloaded media"),
                           (" cache", " temporary files"), (" caches", " temporary files")] where title.hasSuffix(old) {
            return String(title.dropLast(old.count)) + new
        }
        return title
    }
}

extension JunkItem {
    /// The name people see.
    public var plainTitle: String {
        switch ruleID {
        case "projects.buildArtifacts":
            let parts = title.components(separatedBy: " · ")
            guard parts.count == 2 else { return title }
            let what = PlainLanguage.folder(parts[1])?.title.tr ?? parts[1]
            return "\(what) — \(parts[0])"
        case "leftovers.removedApps":
            let parts = title.components(separatedBy: " · ")
            return parts.count == 2 ? "\(parts[0]) — \(parts[1].lowercased().tr)" : title
        case "general.userCaches":
            return String(localized: "\(PlainLanguage.appName(title)) temporary files")
        case "deep.caches":
            let parts = title.components(separatedBy: " · ")
            return parts.count == 2 ? "\(PlainLanguage.appName(parts[0])) \(parts[1].tr)" : title
        case "appCaches.containers", "appCaches.electron":
            let parts = title.components(separatedBy: " · ")
            return String(localized: "\(PlainLanguage.appName(parts[0])) temporary files")
        default:
            if let e = PlainLanguage.entry(forRule: ruleID) { return e.title.tr }
            return PlainLanguage.tidySuffix(RuleCatalog.rule(id: ruleID)?.title ?? title).tr
        }
    }

    /// A short tag that tells apart rows with the same plain title
    /// (for example several "Antigravity temporary files").
    public var plainQualifier: String? {
        switch ruleID {
        case "projects.buildArtifacts", "leftovers.removedApps", "general.userCaches", "deep.caches": return nil
        case "appCaches.containers", "appCaches.electron":
            let parts = title.components(separatedBy: " · ")
            return parts.count == 2 ? parts[1] : nil
        default:
            let base = RuleCatalog.rule(id: ruleID)?.title
            guard title != base, title != plainTitle else { return nil }
            let name = PlainLanguage.appName(title)
            return name
        }
    }

    /// One short sentence saying what it is and what happens if it goes.
    public var plainDetail: String {
        if ruleID == "projects.buildArtifacts", let name = title.components(separatedBy: " · ").last,
           let e = PlainLanguage.folder(name) { return e.why.tr }
        if ruleID == "deep.caches", let kind = title.components(separatedBy: " · ").last {
            switch kind {
            case "activity logs": return "Notes the app wrote about what it did. Safe to clear.".tr
            case "crash reports": return "Reports left after the app crashed. Not needed.".tr
            case "window restore data": return "Remembers open windows. The app starts fresh without it.".tr
            case "graphics cache": return "Pre-built graphics data. Rebuilt automatically.".tr
            case "extension downloads": return "Extension files downloaded again when needed.".tr
            case "scratch files": return "Temporary working files the app no longer needs.".tr
            default: return "Files the app made for speed. It makes them again when needed.".tr
            }
        }
        if let e = PlainLanguage.entry(forRule: ruleID) { return e.why.tr }
        return explanation.what
    }
}

extension Tier {
    /// Wording for normal people.
    public var plainName: String {
        switch self {
        case .safe: "Safe to remove".tr
        case .review: "Check first".tr
        case .guide: "Manual steps".tr
        case .locked: "Protected".tr
        }
    }
}
