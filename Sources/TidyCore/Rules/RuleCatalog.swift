import Foundation

/// Every junk rule, in scan order. Specific rules come first; the broad
/// rules (leftovers, containers, Electron, general caches) run last and skip
/// anything a more specific rule already listed.
public enum RuleCatalog {
    public static var all: [any JunkRule] {
        general + browsers + xcode + iosDevices + androidJS + devTools + video + photoAudio + mail + appCaches + deepDownloads
            + [LeftoversRule(), ContainerCachesRule(), ElectronCachesRule(), ProjectArtifactsRule(), GeneralCachesRule(), DeepCacheRule()]
    }

    public static func rule(id: String) -> (any JunkRule)? {
        all.first { $0.id == id }
    }

    /// The union of every rule's allowed folders.
    public static func allowlist(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        all.flatMap { $0.allowedRoots(env: env, settings: settings) }
    }

    // MARK: Shared explanations

    static let cacheExplanation = Explanation(
        what: "Temporary files the app keeps so pages and media load faster.",
        ifDeleted: "The app downloads or rebuilds them as needed. Logins, cookies and settings are not touched.",
        recreation: .automatically)

    static let buildCacheExplanation = Explanation(
        what: "Downloaded packages and build results kept by a developer tool.",
        ifDeleted: "The next build or install downloads or rebuilds them, so it takes longer once.",
        recreation: .onNextUse)

    static let devTempExplanation = Explanation(
        what: "Temporary build files left behind, often by a build that failed or ran out of space.",
        ifDeleted: "Nothing is lost. Only removed when the tool is not running and the files are at least 1 hour old.",
        recreation: .onNextUse)

    static let hour: TimeInterval = 3_600
    static let day: TimeInterval = 86_400

    // MARK: General

    static var general: [any JunkRule] {
        var logs = PathRule(
            id: "general.logs", category: .general, title: "Logs", tier: .safe,
            explanation: Explanation(
                what: "Text records apps write about what they did.",
                ifDeleted: "Only troubleshooting history is lost. Apps start new logs.",
                recreation: .automatically),
            patterns: ["~/Library/Logs/*"])
        // Folders handled by rules that know which app owns them.
        logs.excludeNames = ["Tidy", "DiagnosticReports", "JetBrains", "Adobe", "CreativeCloud", "Google"]
        logs.blockIfFolderOwnerRunning = true
        logs.minimumAge = day

        var crashes = PathRule(
            id: "general.crashReports", category: .general, title: "Old crash reports", tier: .safe,
            explanation: Explanation(
                what: "Reports macOS saved when an app crashed.",
                ifDeleted: "You can no longer send these old reports to a developer.",
                recreation: .never),
            patterns: ["~/Library/Logs/DiagnosticReports/*", "~/Library/Logs/DiagnosticReports/Retired/*"])
        crashes.filesOnly = true
        crashes.minimumAge = 7 * day

        var incomplete = PathRule(
            id: "general.incompleteDownloads", category: .general, title: "Incomplete downloads", tier: .review,
            explanation: Explanation(
                what: "Downloads that never finished.",
                ifDeleted: "Moved to the Trash. Download the file again if you still need it.",
                recreation: .never),
            patterns: ["~/Downloads/*.crdownload", "~/Downloads/*.download", "~/Downloads/*.part",
                       "~/Downloads/*.partial", "~/Downloads/*.opdownload"])
        incomplete.allowsPersonalFolder = true
        incomplete.minimumAge = day
        incomplete.owners = []

        var installers = PathRule(
            id: "general.installers", category: .general, title: "Old installers", tier: .review,
            explanation: Explanation(
                what: "Disk images and installer packages in Downloads older than 7 days.",
                ifDeleted: "Moved to the Trash. Installed apps keep working.",
                recreation: .never),
            patterns: ["~/Downloads/*.dmg", "~/Downloads/*.pkg", "~/Downloads/*.mpkg", "~/Downloads/*.xip",
                       "~/Downloads/*.ipsw", "~/Downloads/*.apk", "~/Downloads/*.aab"])
        installers.allowsPersonalFolder = true
        installers.minimumAge = 7 * day

        var temp = PathRule(
            id: "general.oldTemp", category: .general, title: "Old temporary files", tier: .review,
            explanation: Explanation(
                what: "Files apps left in your private temporary folder and did not clean up.",
                ifDeleted: "Moved to the Trash. Only items untouched for 3 days and not in use are listed.",
                recreation: .never),
            patterns: ["$TMPDIR/*"])
        temp.excludeNames = ["com.apple.*", "TemporaryItems", "*.sock", "*.socket", "*.pid", "*.lock",
                             "Tidy*", "local.tidy*", "metro-*", "haste-map-*", "expo-*", "eas-*",
                             "react-native-packager-cache-*", "Photoshop Temp*"]
        temp.blockIfFolderOwnerRunning = true
        temp.minimumAge = 3 * day

        var tempCaches = PathRule(
            id: "general.oldTempCaches", category: .general, title: "Old app caches in the system cache folder", tier: .review,
            explanation: Explanation(
                what: "Caches apps keep in your private system cache folder (outside ~/Library).",
                ifDeleted: "Moved to the Trash. Apps rebuild them. Apple's own folders are never listed.",
                recreation: .automatically),
            patterns: ["$CACHEDIR/*"])
        tempCaches.excludeNames = ["com.apple.*", "Tidy*", "local.tidy*", "*.sock", "*.lock"]
        tempCaches.blockIfFolderOwnerRunning = true
        tempCaches.minimumAge = 7 * day

        var trash = PathRule(
            id: "general.trash", category: .general, title: "Empty the Trash", tier: .review,
            explanation: Explanation(
                what: "Items already in your Trash. Until it is emptied, they still take space.",
                ifDeleted: "Deleted permanently. This cannot be undone.",
                recreation: .never),
            patterns: ["~/.Trash/*"])
        trash.deletionOverride = .permanent

        return [logs, crashes, incomplete, installers, temp, tempCaches, trash]
    }

    // MARK: Browsers & chat (never cookies, logins or local storage)

    static func chromium(_ id: String, _ name: String, base: String, owners: [String]) -> [any JunkRule] {
        var cache = PathRule(
            id: "browser.\(id)", category: .browsersChat, title: "\(name) cache", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["\(base)/*/Cache", "\(base)/*/Code Cache", "\(base)/*/GPUCache",
                       "\(base)/*/DawnGraphiteCache", "\(base)/*/DawnWebGPUCache",
                       "\(base)/GrShaderCache", "\(base)/ShaderCache", "\(base)/GraphiteDawnCache",
                       "\(base)/component_crx_cache"])
        cache.owners = owners
        var media = PathRule(
            id: "browser.\(id).offline", category: .browsersChat, title: "\(name) offline site data", tier: .review,
            explanation: Explanation(
                what: "Files websites stored for offline use (service worker caches).",
                ifDeleted: "Moved to the Trash. Sites re-download them; offline copies are gone until then.",
                recreation: .onNextUse),
            patterns: ["\(base)/*/Service Worker/CacheStorage"])
        media.owners = owners
        return [cache, media]
    }

    static var browsers: [any JunkRule] {
        var safari = PathRule(
            id: "browser.safari", category: .browsersChat, title: "Safari cache", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Caches/com.apple.Safari/*",
                       "~/Library/Containers/com.apple.Safari/Data/Library/Caches/*"])
        safari.owners = ["com.apple.safari", "safari"]
        safari.excludeNames = ["*.plist", "Extensions"]

        var chromeCaches = PathRule(
            id: "browser.chromeCaches", category: .browsersChat, title: "Chromium browser caches", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Caches/Google/Chrome/*/Cache", "~/Library/Caches/Google/Chrome/*/Code Cache",
                       "~/Library/Caches/BraveSoftware/Brave-Browser/*/Cache",
                       "~/Library/Caches/Microsoft Edge/*/Cache",
                       "~/Library/Caches/Arc/User Data/*/Cache"])
        chromeCaches.owners = ["google chrome", "brave browser", "microsoft edge", "arc"]

        var firefox = PathRule(
            id: "browser.firefox", category: .browsersChat, title: "Firefox cache", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Caches/Firefox/Profiles/*/cache2", "~/Library/Caches/Firefox/Profiles/*/startupCache",
                       "~/Library/Caches/Firefox/Profiles/*/thumbnails"])
        firefox.owners = ["firefox", "org.mozilla.firefox"]

        func electron(_ id: String, _ name: String, bases: [String], owners: [String]) -> [any JunkRule] {
            var cache = PathRule(
                id: "chat.\(id)", category: .browsersChat, title: "\(name) cache", tier: .safe,
                explanation: cacheExplanation,
                patterns: bases.flatMap { ["\($0)/Cache", "\($0)/Code Cache", "\($0)/GPUCache",
                                           "\($0)/DawnGraphiteCache", "\($0)/DawnWebGPUCache"] })
            cache.owners = owners
            var offline = PathRule(
                id: "chat.\(id).offline", category: .browsersChat, title: "\(name) offline media", tier: .review,
                explanation: Explanation(
                    what: "Media and files the app saved for offline use.",
                    ifDeleted: "Moved to the Trash. The app downloads them again when you open them.",
                    recreation: .onNextUse),
                patterns: bases.map { "\($0)/Service Worker/CacheStorage" })
            offline.owners = owners
            return [cache, offline]
        }

        var spotify = PathRule(
            id: "media.spotify", category: .browsersChat, title: "Spotify offline media cache", tier: .review,
            explanation: Explanation(
                what: "Music Spotify stored for streaming and offline listening.",
                ifDeleted: "Moved to the Trash. Downloaded playlists must be downloaded again.",
                recreation: .onNextUse),
            patterns: ["~/Library/Caches/com.spotify.client/Data",
                       "~/Library/Application Support/Spotify/PersistentCache/Storage"])
        spotify.owners = ["spotify", "com.spotify.client"]

        var telegram = PathRule(
            id: "chat.telegram.media", category: .browsersChat, title: "Telegram media cache", tier: .review,
            explanation: Explanation(
                what: "Photos and videos Telegram downloaded while you scrolled chats.",
                ifDeleted: "Moved to the Trash. Telegram downloads media again when you open it.",
                recreation: .onNextUse),
            patterns: ["~/Library/Group Containers/*.ru.keepcoder.Telegram/stable/account-*/postbox/media"])
        telegram.owners = ["telegram", "ru.keepcoder.telegram"]

        var zoom = PathRule(
            id: "chat.zoom", category: .browsersChat, title: "Zoom cache", tier: .safe,
            explanation: cacheExplanation, patterns: ["~/Library/Caches/us.zoom.xos/*"])
        zoom.owners = ["zoom.us", "us.zoom.xos"]

        var whatsapp = PathRule(
            id: "chat.whatsapp", category: .browsersChat, title: "WhatsApp cache", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Containers/net.whatsapp.WhatsApp/Data/Library/Caches/*"])
        whatsapp.owners = ["whatsapp", "net.whatsapp.whatsapp"]

        return [safari, chromeCaches, firefox, spotify, telegram, zoom, whatsapp]
            + chromium("chrome", "Chrome", base: "~/Library/Application Support/Google/Chrome", owners: ["google chrome", "com.google.chrome"])
            + chromium("brave", "Brave", base: "~/Library/Application Support/BraveSoftware/Brave-Browser", owners: ["brave browser", "com.brave.browser"])
            + chromium("edge", "Edge", base: "~/Library/Application Support/Microsoft Edge", owners: ["microsoft edge", "com.microsoft.edgemac"])
            + chromium("arc", "Arc", base: "~/Library/Application Support/Arc/User Data", owners: ["arc", "company.thebrowser.browser"])
            + chromium("vivaldi", "Vivaldi", base: "~/Library/Application Support/Vivaldi", owners: ["vivaldi", "com.vivaldi.vivaldi"])
            + electron("slack", "Slack", bases: ["~/Library/Application Support/Slack",
                                                  "~/Library/Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack"],
                       owners: ["slack", "com.tinyspeck.slackmacgap"])
            + electron("discord", "Discord", bases: ["~/Library/Application Support/discord"], owners: ["discord", "com.hnc.discord"])
            + electron("teams", "Microsoft Teams",
                       bases: ["~/Library/Containers/com.microsoft.teams2/Data/Library/Application Support/Microsoft/MSTeams/EBWebView/*"],
                       owners: ["microsoft teams*", "com.microsoft.teams2"])
            + electron("messenger", "Messenger", bases: ["~/Library/Application Support/Messenger"], owners: ["messenger"])
    }

    // MARK: Xcode & iOS

    static var xcode: [any JunkRule] {
        let xcodeOwners = ["xcode", "xcodebuild", "com.apple.dt.xcode"]
        var derived = PathRule(
            id: "xcode.derivedData", category: .xcodeIOS, title: "DerivedData", tier: .safe,
            explanation: Explanation(
                what: "Xcode's build products and indexes.",
                ifDeleted: "The next build of each project is a full build and re-indexes once.",
                recreation: .onNextUse),
            patterns: ["~/Library/Developer/Xcode/DerivedData/*"])
        derived.owners = xcodeOwners

        var deviceSupport = PathRule(
            id: "xcode.deviceSupport", category: .xcodeIOS, title: "Device support files", tier: .safe,
            explanation: Explanation(
                what: "Debug symbols Xcode copied from iPhones and other devices you connected.",
                ifDeleted: "Xcode copies them again the next time that device is connected.",
                recreation: .onNextUse),
            patterns: ["~/Library/Developer/Xcode/iOS DeviceSupport/*", "~/Library/Developer/Xcode/watchOS DeviceSupport/*",
                       "~/Library/Developer/Xcode/tvOS DeviceSupport/*", "~/Library/Developer/Xcode/visionOS DeviceSupport/*",
                       "~/Library/Developer/Xcode/macOS DeviceSupport/*"])
        deviceSupport.owners = xcodeOwners

        var xcodeCaches = PathRule(
            id: "xcode.caches", category: .xcodeIOS, title: "Xcode caches", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Caches/com.apple.dt.Xcode/*", "~/Library/Developer/CoreSimulator/Caches/*",
                       "~/Library/Developer/Xcode/UserData/Previews/*", "~/Library/Developer/Xcode/DocumentationCache/*",
                       "~/Library/Developer/Xcode/UserData/IB Support/*", "~/Library/Developer/Xcode/Products/*"])
        xcodeCaches.owners = xcodeOwners + ["simulator", "com.apple.coresimulator.coresimulatorservice"]

        var archives = PathRule(
            id: "xcode.archives", category: .xcodeIOS, title: "Xcode archives", tier: .review,
            explanation: Explanation(
                what: "App builds you archived for the App Store or TestFlight, with their debug symbols.",
                ifDeleted: "Moved to the Trash. Crash reports for those versions can no longer be symbolicated.",
                recreation: .never),
            patterns: ["~/Library/Developer/Xcode/Archives/*/*.xcarchive"])
        archives.owners = xcodeOwners

        return [derived, deviceSupport, xcodeCaches, UnavailableSimulatorsRule(), archives]
    }

    // MARK: Android & JS

    /// Deep Scan only: big downloads that come back by themselves when needed.
    static var deepDownloads: [any JunkRule] {
        var claude = PathRule(
            id: "deep.claudeVM", category: .appCaches, title: "Claude virtual computer", tier: .review,
            explanation: Explanation(
                what: "The virtual computer the Claude app downloads for Cowork.",
                ifDeleted: "Downloaded again when you next use it. Files saved only inside it are lost.",
                recreation: .onNextUse),
            patterns: ["~/Library/Application Support/Claude/vm_bundles/*"])
        claude.owners = ["claude"]
        claude.advancedOnly = true

        var jdks = PathRule(
            id: "deep.gradleJDKs", category: .devTools, title: "Java kits downloaded by Gradle", tier: .review,
            explanation: buildCacheExplanation, patterns: ["~/.gradle/jdks/*"])
        jdks.owners = ["java", "gradle*", "studio", "android studio"]
        jdks.advancedOnly = true
        jdks.excludeNames = ["*.lock", "CACHEDIR.TAG"]
        return [claude, jdks]
    }

    static var androidJS: [any JunkRule] {
        var gradle = PathRule(
            id: "android.gradle", category: .androidJS, title: "Gradle caches", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.gradle/caches/*", "~/.gradle/daemon/*/*.log", "~/.gradle/native/*"])
        gradle.owners = ["java", "gradle*", "studio", "android studio", "com.google.android.studio"]
        gradle.excludeNames = ["*.lock", "journal-*"]

        var npm = PathRule(
            id: "js.npm", category: .androidJS, title: "npm cache", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.npm/_cacache", "~/.npm/_logs", "~/.npm/_npx"])
        npm.owners = ["npm", "npx"]

        var yarn = PathRule(
            id: "js.yarn", category: .androidJS, title: "Yarn cache", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/Library/Caches/Yarn/*", "~/.yarn/berry/cache"])
        yarn.owners = ["yarn"]

        var pnpm = PathRule(
            id: "js.pnpm", category: .androidJS, title: "pnpm store", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/Library/Caches/pnpm/*", "~/Library/pnpm/store/*"])
        pnpm.owners = ["pnpm"]

        var metro = PathRule(
            id: "js.metro", category: .androidJS, title: "Metro bundler temp", tier: .safe,
            explanation: devTempExplanation,
            patterns: ["$TMPDIR/metro-*", "$TMPDIR/haste-map-*", "$TMPDIR/react-native-packager-cache-*"])
        metro.owners = ["node", "watchman"]
        metro.minimumAge = hour

        var expo = PathRule(
            id: "js.expo", category: .androidJS, title: "Expo caches", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.expo/native-modules-cache", "~/.expo/schema-cache", "~/.expo/android-apk-cache",
                       "~/.expo/ios-simulator-app-cache", "$TMPDIR/expo-*"])
        expo.owners = ["node", "expo"]
        expo.minimumAge = hour

        var eas = PathRule(
            id: "js.easTemp", category: .androidJS, title: "EAS build temp files", tier: .safe,
            explanation: devTempExplanation,
            patterns: ["$TMPDIR/eas-build-*", "$TMPDIR/eas-cli-*", "$TMPDIR/eas-local-*"])
        eas.owners = ["node", "eas", "java", "gradle*", "xcodebuild", "fastlane", "pod"]
        eas.minimumAge = hour

        var avd = PathRule(
            id: "android.avd", category: .androidJS, title: "Android emulators (AVDs)", tier: .review,
            explanation: Explanation(
                what: "Android virtual devices with their disk images.",
                ifDeleted: "Moved to the Trash. Create the emulator again in Android Studio if you need it.",
                recreation: .never),
            patterns: ["~/.android/avd/*.avd"])
        avd.owners = ["qemu-system-*", "emulator", "studio"]

        var ndk = PathRule(
            id: "android.oldSDK", category: .androidJS, title: "Older Android NDK and build tools", tier: .review,
            explanation: Explanation(
                what: "Older NDK and build-tools versions. The newest of each is kept.",
                ifDeleted: "Moved to the Trash. A project pinned to an old version downloads it again.",
                recreation: .onNextUse),
            patterns: ["~/Library/Android/sdk/ndk/*", "~/Library/Android/sdk/build-tools/*"])
        ndk.keepNewest = 1
        ndk.owners = ["studio", "java", "gradle*"]

        var images = PathRule(
            id: "android.systemImages", category: .androidJS, title: "Android system images", tier: .review,
            explanation: Explanation(
                what: "Operating system images used by Android emulators.",
                ifDeleted: "Moved to the Trash. Emulators that use them will not start until re-downloaded.",
                recreation: .onNextUse),
            patterns: ["~/Library/Android/sdk/system-images/*/*/*"])
        images.owners = ["qemu-system-*", "emulator", "studio"]

        var gradleWrapper = PathRule(
            id: "android.gradleWrapper", category: .androidJS, title: "Older Gradle versions", tier: .review,
            explanation: Explanation(
                what: "Gradle versions downloaded by projects' Gradle wrapper. The newest is kept.",
                ifDeleted: "Moved to the Trash. A project that needs an old version downloads it again.",
                recreation: .onNextUse),
            patterns: ["~/.gradle/wrapper/dists/*"])
        gradleWrapper.keepNewest = 1
        gradleWrapper.owners = ["java", "gradle*", "studio"]

        var studio = PathRule(
            id: "android.studioCaches", category: .androidJS, title: "Android Studio caches and logs", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Caches/Google/AndroidStudio*", "~/Library/Logs/Google/AndroidStudio*"])
        studio.owners = ["studio", "android studio", "com.google.android.studio*"]

        var nodeGyp = PathRule(
            id: "js.nodeGyp", category: .androidJS, title: "node-gyp headers", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.node-gyp/*", "~/Library/Caches/node-gyp/*"])
        nodeGyp.owners = ["node", "npm"]

        var bun = PathRule(
            id: "js.bun", category: .androidJS, title: "Bun cache", tier: .safe,
            explanation: buildCacheExplanation, patterns: ["~/.bun/install/cache"])
        bun.owners = ["bun"]

        var cypress = PathRule(
            id: "js.cypress", category: .androidJS, title: "Older Cypress versions", tier: .review,
            explanation: Explanation(
                what: "Test runner versions Cypress downloaded. The newest is kept.",
                ifDeleted: "Moved to the Trash. A project pinned to an old version downloads it again.",
                recreation: .onNextUse),
            patterns: ["~/Library/Caches/Cypress/*"])
        cypress.keepNewest = 1
        cypress.owners = ["cypress", "node"]

        return [gradle, npm, yarn, pnpm, metro, expo, eas, avd, ndk, images, gradleWrapper, studio, nodeGyp, bun, cypress]
    }

    // MARK: Other dev tools

    static var devTools: [any JunkRule] {
        var brew = PathRule(
            id: "dev.homebrew", category: .devTools, title: "Homebrew cache", tier: .safe,
            explanation: buildCacheExplanation, patterns: ["~/Library/Caches/Homebrew/*"])
        brew.owners = ["brew"]

        var pip = PathRule(
            id: "dev.pip", category: .devTools, title: "pip cache", tier: .safe,
            explanation: buildCacheExplanation, patterns: ["~/Library/Caches/pip/*", "~/Library/Caches/pypoetry/cache"])
        pip.owners = ["pip", "pip3", "poetry"]

        var pods = PathRule(
            id: "dev.cocoapods", category: .devTools, title: "CocoaPods cache", tier: .safe,
            explanation: buildCacheExplanation, patterns: ["~/Library/Caches/CocoaPods/*"])
        pods.owners = ["pod"]

        var swiftpm = PathRule(
            id: "dev.swiftpm", category: .devTools, title: "Swift Package Manager cache", tier: .safe,
            explanation: buildCacheExplanation, patterns: ["~/Library/Caches/org.swift.swiftpm/*"])
        swiftpm.owners = ["swift-build", "swift-package", "xcodebuild", "xcode"]

        func editor(_ id: String, _ name: String, base: String, owners: [String]) -> any JunkRule {
            var rule = PathRule(
                id: "dev.\(id)", category: .devTools, title: "\(name) cache", tier: .safe,
                explanation: cacheExplanation,
                patterns: ["\(base)/Cache", "\(base)/CachedData", "\(base)/Code Cache", "\(base)/GPUCache",
                           "\(base)/CachedExtensionVSIXs", "\(base)/DawnGraphiteCache", "\(base)/DawnWebGPUCache"])
            rule.owners = owners
            return rule
        }

        var playwright = PathRule(
            id: "dev.playwright", category: .devTools, title: "Playwright browsers", tier: .review,
            explanation: Explanation(
                what: "Browser builds Playwright downloaded for automated tests.",
                ifDeleted: "Moved to the Trash. Run `npx playwright install` before the next test run.",
                recreation: .onNextUse),
            patterns: ["~/Library/Caches/ms-playwright/*"])
        playwright.owners = ["node"]

        var models = PathRule(
            id: "dev.aiModels", category: .devTools, title: "Local AI models", tier: .review,
            explanation: Explanation(
                what: "Large language and image models downloaded by Ollama, LM Studio or Hugging Face.",
                ifDeleted: "Moved to the Trash. Download the model again to use it. Downloads can be many GB.",
                recreation: .onNextUse),
            patterns: ["~/.ollama/models", "~/.cache/huggingface/hub/*", "~/.lmstudio/models/*/*",
                       "~/.cache/lm-studio/models/*/*"])
        models.owners = ["ollama", "lm studio", "lms"]

        var xdg = PathRule(
            id: "dev.xdgCache", category: .devTools, title: "Command-line tool caches (~/.cache)", tier: .safe,
            explanation: Explanation(
                what: "The shared cache folder used by command-line tools (uv, pre-commit, puppeteer, Go and others).",
                ifDeleted: "Each tool downloads or rebuilds what it needs the next time it runs.",
                recreation: .onNextUse),
            patterns: ["~/.cache/*"])
        xdg.excludeNames = ["huggingface", "lm-studio"]
        xdg.blockIfFolderOwnerRunning = true
        xdg.reviewAbove = 2_000_000_000
        xdg.minimumAge = hour

        var cargo = PathRule(
            id: "dev.cargo", category: .devTools, title: "Rust (Cargo) download cache", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.cargo/registry/cache", "~/.cargo/registry/src", "~/.cargo/git/checkouts"])
        cargo.owners = ["cargo", "rustc", "rust-analyzer"]

        var maven = PathRule(
            id: "dev.maven", category: .devTools, title: "Maven repository", tier: .review,
            explanation: Explanation(
                what: "Java libraries Maven downloaded for your projects.",
                ifDeleted: "Moved to the Trash. The next build downloads what it needs again, which can take a while.",
                recreation: .onNextUse),
            patterns: ["~/.m2/repository"])
        maven.owners = ["java", "mvn"]

        var composer = PathRule(
            id: "dev.composer", category: .devTools, title: "Composer cache", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.composer/cache/*", "~/.config/composer/cache/*"])
        composer.owners = ["composer", "php"]

        var wpcli = PathRule(
            id: "dev.wpcli", category: .devTools, title: "WP-CLI cache", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/.wp-cli/cache/*"])
        wpcli.owners = ["wp", "php"]

        var conda = PathRule(
            id: "dev.conda", category: .devTools, title: "Conda package downloads", tier: .safe,
            explanation: buildCacheExplanation,
            patterns: ["~/miniconda3/pkgs/*.tar.bz2", "~/miniconda3/pkgs/*.conda",
                       "~/anaconda3/pkgs/*.tar.bz2", "~/anaconda3/pkgs/*.conda",
                       "~/miniforge3/pkgs/*.tar.bz2", "~/miniforge3/pkgs/*.conda",
                       "~/.conda/pkgs/*.tar.bz2", "~/.conda/pkgs/*.conda"])
        conda.owners = ["conda", "mamba"]

        var pub = PathRule(
            id: "dev.pubCache", category: .devTools, title: "Dart and Flutter packages", tier: .review,
            explanation: Explanation(
                what: "Packages downloaded by `flutter pub get` or `dart pub get`.",
                ifDeleted: "Moved to the Trash. Run `flutter pub get` in a project before it builds again.",
                recreation: .onNextUse),
            patterns: ["~/.pub-cache/hosted/*"])
        pub.owners = ["dart", "flutter"]

        var jetbrains = PathRule(
            id: "dev.jetbrains", category: .devTools, title: "JetBrains IDE caches and logs", tier: .safe,
            explanation: Explanation(
                what: "Indexes and caches of PhpStorm, WebStorm, IntelliJ and other JetBrains IDEs.",
                ifDeleted: "The IDE re-indexes your projects on the next start. Settings and plugins are kept.",
                recreation: .automatically),
            patterns: ["~/Library/Caches/JetBrains/*", "~/Library/Logs/JetBrains/*"])
        jetbrains.owners = ["com.jetbrains.*", "phpstorm", "webstorm", "idea", "pycharm", "goland", "clion",
                            "rider", "rubymine", "datagrip", "fleet", "jetbrains toolbox"]

        var workspaces = PathRule(
            id: "dev.vscodeWorkspaces", category: .devTools, title: "VS Code data of old workspaces", tier: .review,
            explanation: Explanation(
                what: "Editor state VS Code keeps for each folder you opened, for folders not opened in 90 days.",
                ifDeleted: "Moved to the Trash. Opening that folder again starts with fresh editor state (open tabs, history).",
                recreation: .onNextUse),
            patterns: ["~/Library/Application Support/Code/User/workspaceStorage/*",
                       "~/Library/Application Support/Cursor/User/workspaceStorage/*"])
        workspaces.owners = ["code", "com.microsoft.vscode", "cursor"]
        workspaces.minimumAge = 90 * day

        return [brew, pip, pods, swiftpm, xdg, cargo, maven, composer, wpcli, conda, pub, jetbrains, workspaces,
                editor("vscode", "VS Code", base: "~/Library/Application Support/Code", owners: ["code", "com.microsoft.vscode"]),
                editor("cursor", "Cursor", base: "~/Library/Application Support/Cursor", owners: ["cursor", "com.todesktop.*"]),
                playwright, models]
    }

    // MARK: Video editing

    static var video: [any JunkRule] {
        var adobe = PathRule(
            id: "video.adobeMediaCache", category: .videoEditing, title: "Premiere / After Effects media cache", tier: .safe,
            explanation: Explanation(
                what: "Audio and preview files Adobe apps build from your footage.",
                ifDeleted: "Your projects and footage are untouched. Adobe rebuilds the cache when a project opens.",
                recreation: .automatically),
            patterns: ["~/Library/Application Support/Adobe/Common/Media Cache Files/*",
                       "~/Library/Application Support/Adobe/Common/Media Cache/*",
                       "~/Library/Application Support/Adobe/Common/Peak Files/*"])
        adobe.owners = ["adobe premiere pro*", "after effects*", "adobe after effects*", "adobe media encoder*",
                        "com.adobe.premierepro*", "com.adobe.aftereffects*"]
        adobe.locate = (apps: ["Adobe Premiere Pro*.app", "Adobe After Effects*.app", "Adobe Premiere Pro*", "Adobe After Effects*"],
                        appName: "Premiere Pro / After Effects",
                        hint: "Premiere Pro → Settings → Media Cache shows the folder.")

        var capcut = PathRule(
            id: "video.capcutCache", category: .videoEditing, title: "CapCut cache", tier: .safe,
            explanation: Explanation(
                what: "Thumbnails, effects and previews CapCut downloads and renders.",
                ifDeleted: "Your CapCut projects are never touched. CapCut rebuilds the cache.",
                recreation: .automatically),
            patterns: ["~/Movies/CapCut/User Data/Cache/*",
                       "~/Library/Containers/com.lemon.lvoverseas/Data/Movies/CapCut/User Data/Cache/*"])
        capcut.allowsPersonalFolder = true            // a named cache path inside Movies
        capcut.forbiddenComponents = ["Projects"]     // never CapCut projects
        capcut.owners = ["capcut", "com.lemon.lvoverseas"]
        capcut.locate = (apps: ["CapCut.app"], appName: "CapCut",
                         hint: "CapCut → Settings → Cache shows the folder. Choose the Cache folder, never Projects.")

        var davinci = PathRule(
            id: "video.davinciCacheClip", category: .videoEditing, title: "DaVinci Resolve CacheClip", tier: .review,
            explanation: Explanation(
                what: "Render cache and optimized media DaVinci Resolve created.",
                ifDeleted: "Moved to the Trash. Resolve renders them again when needed, which takes time.",
                recreation: .onNextUse),
            patterns: ["~/Movies/CacheClip/*"])
        davinci.allowsPersonalFolder = true
        davinci.owners = ["resolve", "davinci resolve"]
        davinci.locate = (apps: ["DaVinci Resolve*"], appName: "DaVinci Resolve",
                          hint: "Resolve → Project Settings → Master Settings → Working Folders → Cache files location.")

        var fcp = PathRule(
            id: "video.finalCutCache", category: .videoEditing, title: "Final Cut render and proxy cache", tier: .review,
            explanation: Explanation(
                what: "External Final Cut cache bundles with render files and proxies.",
                ifDeleted: "Moved to the Trash. Final Cut re-renders when needed. Libraries are never touched.",
                recreation: .onNextUse),
            patterns: ["~/Movies/*.fcpcache", "~/Movies/*/*.fcpcache"])
        fcp.allowsPersonalFolder = true
        fcp.owners = ["final cut pro", "com.apple.finalcut*"]

        return [adobe, capcut, davinci, fcp]
    }

    // MARK: Photo & audio

    static var photoAudio: [any JunkRule] {
        var photoshop = PathRule(
            id: "photo.photoshopTemp", category: .photoAudio, title: "Photoshop temp files", tier: .safe,
            explanation: Explanation(
                what: "Scratch files Photoshop left behind after quitting or crashing.",
                ifDeleted: "Nothing is lost. Only removed while Photoshop is not running.",
                recreation: .never),
            patterns: ["$TMPDIR/Photoshop Temp*", "$TMPDIR/*/Photoshop Temp*"])
        photoshop.owners = ["adobe photoshop*", "photoshop", "com.adobe.photoshop*"]
        photoshop.minimumAge = hour

        var lightroom = PathRule(
            id: "photo.lightroomPreviews", category: .photoAudio, title: "Lightroom previews", tier: .review,
            explanation: Explanation(
                what: "Preview images Lightroom Classic built from your photos.",
                ifDeleted: "Moved to the Trash. Photos are untouched; previews rebuild slowly. Smart Previews are needed for offline editing.",
                recreation: .onNextUse),
            patterns: ["~/Pictures/Lightroom/*Previews.lrdata", "~/Pictures/Lightroom/*/*Previews.lrdata"])
        lightroom.allowsPersonalFolder = true
        lightroom.owners = ["adobe lightroom classic", "com.adobe.lightroomclassic*"]

        return [photoshop, lightroom]
    }

    // MARK: iPhone & iPad

    static var iosDevices: [any JunkRule] {
        var updates = PathRule(
            id: "ios.softwareUpdates", category: .iosDevices, title: "Downloaded iPhone and iPad updates", tier: .safe,
            explanation: Explanation(
                what: "iOS and iPadOS installers Finder downloaded to update or restore a device.",
                ifDeleted: "Finder downloads the update again the next time it is needed.",
                recreation: .onNextUse),
            patterns: ["~/Library/iTunes/iPhone Software Updates/*.ipsw", "~/Library/iTunes/iPad Software Updates/*.ipsw",
                       "~/Library/iTunes/iPod Software Updates/*.ipsw"])
        updates.owners = ["ampdevicesagent", "itunes"]
        updates.minimumAge = day
        return [IOSBackupsRule(), updates]
    }

    // MARK: Mail

    static var mail: [any JunkRule] {
        var downloads = PathRule(
            id: "mail.downloads", category: .mail, title: "Mail attachment copies", tier: .safe,
            explanation: Explanation(
                what: "Copies of attachments Mail saved when you opened or previewed them.",
                ifDeleted: "The emails and their attachments stay in Mail. Mail saves a new copy when you open one.",
                recreation: .onNextUse),
            patterns: ["~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/*",
                       "~/Library/Mail Downloads/*"])
        downloads.owners = ["mail", "com.apple.mail"]
        downloads.minimumAge = 7 * day
        return [downloads]
    }

    // MARK: App caches

    static var appCaches: [any JunkRule] {
        var crashpad = PathRule(
            id: "appCaches.crashpad", category: .appCaches, title: "App crash dumps", tier: .safe,
            explanation: Explanation(
                what: "Crash dumps that Chrome, Electron apps and others saved after a crash.",
                ifDeleted: "Only old crash information is lost. Nothing the app needs.",
                recreation: .never),
            patterns: ["~/Library/Application Support/*/Crashpad/completed/*",
                       "~/Library/Application Support/*/Crashpad/pending/*",
                       "~/Library/Application Support/*/*/Crashpad/completed/*",
                       "~/Library/Application Support/*/*/Crashpad/pending/*",
                       "~/Library/Caches/*/Crashpad/completed/*"])
        crashpad.filesOnly = true
        crashpad.minimumAge = day

        var savedState = PathRule(
            id: "appCaches.savedState", category: .appCaches, title: "Saved window state", tier: .safe,
            explanation: Explanation(
                what: "Window positions apps save so they reopen where you left them.",
                ifDeleted: "The app opens with its default windows the next time. Documents are not touched.",
                recreation: .automatically),
            patterns: ["~/Library/Saved Application State/*.savedState"])
        savedState.blockIfFolderOwnerRunning = true
        savedState.minimumAge = 7 * day

        var steam = PathRule(
            id: "appCaches.steam", category: .appCaches, title: "Steam caches", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Application Support/Steam/appcache/*", "~/Library/Application Support/Steam/depotcache/*",
                       "~/Library/Application Support/Steam/config/htmlcache/*", "~/Library/Application Support/Steam/logs/*"])
        steam.owners = ["steam", "steam_osx", "steamwebhelper", "com.valvesoftware.steam"]

        var adobe = PathRule(
            id: "appCaches.adobe", category: .appCaches, title: "Adobe app caches", tier: .safe,
            explanation: cacheExplanation,
            patterns: ["~/Library/Caches/Adobe/*", "~/Library/Logs/Adobe/*", "~/Library/Logs/CreativeCloud/*"])
        adobe.owners = ["adobe *", "creative cloud", "com.adobe.*", "photoshop", "illustrator", "after effects*"]
        adobe.reviewAbove = GeneralCachesRule.reviewAbove

        return [crashpad, savedState, steam, adobe]
    }
}
