import Foundation

/// Where a delete request comes from. Each engine has its own, stricter or
/// looser, set of places it may touch.
public enum DeletionContext: Sendable, Equatable {
    /// Safe tier from Smart Scan, after the user confirmed: permanent delete,
    /// allowlist only (safety rules 1 and 3).
    case safeClean
    /// Review tier ticked by the user: moved to the Trash, allowlist only.
    case reviewClean
    /// Large Files and Duplicates: hand-picked, Trash only, never inside
    /// packages (safety rule 4).
    case userPicked
    /// Apps: the app bundle plus its own support files, Trash only.
    case appRemoval(bundleID: String, appName: String)
    /// Space Explorer and App Data: any folder or file the user picks in their
    /// own home (including app data inside ~/Library), Trash only.
    case explorer
}

/// A folder a rule may clean inside. The root itself is never deleted.
public struct AllowedRoot: Sendable, Hashable {
    public let url: URL
    /// True only for named cache paths inside Documents, Desktop, Downloads,
    /// Movies, Pictures or Music (for example CapCut's Cache folder).
    public let allowsPersonalFolder: Bool
    /// Path components that are never allowed below this root, compared
    /// case-insensitively (for example "Projects" for CapCut).
    public let forbiddenComponents: [String]

    public init(_ url: URL, allowsPersonalFolder: Bool = false, forbiddenComponents: [String] = []) {
        self.url = url.standardizedFileURL
        self.allowsPersonalFolder = allowsPersonalFolder
        self.forbiddenComponents = forbiddenComponents
    }
}

public enum PathViolation: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyPath
    case notAbsolute
    case rootPath
    case parentTraversal
    case symlinkEscape
    case outsideAllowlist
    case personalFolder
    case locked(String)
    case insidePackage(String)
    case excludedByUser
    case historyLog
    case missing
    case identityChanged
    case tierNotAllowed

    public var description: String {
        switch self {
        case .emptyPath: "Empty path".tr
        case .notAbsolute: "Path is not absolute".tr
        case .rootPath: "Refusing a top-level folder".tr
        case .parentTraversal: "Path contains '..' or '.'".tr
        case .symlinkEscape: "A symlink in the path leads outside the allowed folders".tr
        case .outsideAllowlist: "Outside the folders Tidy may clean".tr
        case .personalFolder: "Inside a personal folder the cleaner may not enter".tr
        case .locked(let why): String(localized: "Locked: \(why)")
        case .insidePackage(let name): String(localized: "Inside the package \(name)")
        case .excludedByUser: "On your exclusion list".tr
        case .historyLog: "Tidy's own history log is never deleted".tr
        case .missing: "No longer exists".tr
        case .identityChanged: "Changed since the scan".tr
        case .tierNotAllowed: "This tier is never deleted".tr
        }
    }
}

/// The single gate every delete passes through, immediately before it runs
/// (safety rule 5). The UI has no way around it: `Cleaner` is the only code
/// that removes files and it always asks this type first.
public struct PathValidator: Sendable {
    public let env: TidyEnvironment
    public let allowlist: [AllowedRoot]
    public let exclusions: [URL]

    public init(env: TidyEnvironment, allowlist: [AllowedRoot], exclusions: [URL] = []) {
        self.env = env
        self.allowlist = allowlist
        self.exclusions = exclusions
    }

    // MARK: Static lists

    /// System locations that are Locked everywhere.
    static let systemRoots = ["/System", "/usr", "/bin", "/sbin", "/etc", "/Library",
                              "/private", "/var", "/cores", "/opt", "/Volumes", "/dev", "/tmp"]

    /// Any path component with one of these names is Locked.
    static let lockedComponentNames: Set<String> = [
        ".git", ".ssh", ".gnupg", ".aws", ".kube", ".docker", ".config/gh",
        "keychains", "mobile documents", ".password-store", "1password"
    ]

    /// Key and certificate files.
    static let keyExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "cer", "crt", "der", "p8", "keystore", "jks",
        "mobileprovision", "provisionprofile", "gpg", "asc", "kdbx", "keychain", "keychain-db", "ovpn"
    ]
    static let keyFileNames: Set<String> = [
        "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "id_rsa.pub", "id_dsa.pub", "id_ecdsa.pub",
        "id_ed25519.pub", "credentials", ".netrc", ".npmrc", ".pypirc", "known_hosts", "authorized_keys"
    ]

    /// Source code files are Locked everywhere (safety rule 2).
    static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "h", "hpp", "hh", "c", "cc", "cpp", "cxx", "kt", "kts", "java",
        "js", "mjs", "cjs", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "php", "cs", "dart",
        "vue", "svelte", "scala", "sh", "zsh", "bash", "fish", "sql", "gradle", "lua", "pl",
        "r", "ex", "exs", "erl", "hs", "clj", "groovy", "zig", "nim", "ml", "fs", "vb", "asm"
    ]

    /// Library-style packages whose insides are Locked everywhere.
    static let lockedLibraryExtensions: Set<String> = [
        "photoslibrary", "fcpbundle", "imovielibrary", "musiclibrary", "tvlibrary",
        "logicx", "band", "lrlibrary", "aplibrary", "photolibrary", "migratedphotolibrary"
    ]

    /// Package types: Large Files and Duplicates never reach inside these.
    static let packageExtensions: Set<String> = lockedLibraryExtensions.union([
        "app", "bundle", "framework", "xcarchive", "plugin", "kext", "xcodeproj", "xcworkspace",
        "playground", "rtfd", "pages", "numbers", "key", "sparsebundle", "lrdata", "fcpcache",
        "dvdmedia", "appex", "docset", "pkg", "mpkg", "scptd", "savedstate", "simruntime"
    ])

    /// ~/Library subfolders that may hold an app's own files (Apps engine).
    static let appSupportFolders = [
        "Library/Application Support", "Library/Caches", "Library/Preferences", "Library/Containers",
        "Library/Group Containers", "Library/Saved Application State", "Library/Logs",
        "Library/HTTPStorages", "Library/WebKit", "Library/LaunchAgents", "Library/Cookies",
        "Library/Application Scripts"
    ]

    // MARK: Public API

    /// Validate a raw path string (catches empty and relative input before
    /// URL normalisation can hide it).
    @discardableResult
    public func validate(path: String, context: DeletionContext,
                         expectedIdentity: FileIdentity? = nil) throws -> URL {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PathViolation.emptyPath }
        guard path.hasPrefix("/") else { throw PathViolation.notAbsolute }
        return try validate(URL(fileURLWithPath: path), context: context, expectedIdentity: expectedIdentity)
    }

    /// Returns the canonical URL to delete, or throws why it must not be.
    @discardableResult
    public func validate(_ url: URL, context: DeletionContext,
                         expectedIdentity: FileIdentity? = nil) throws -> URL {
        let rawPath = url.path
        guard !rawPath.isEmpty else { throw PathViolation.emptyPath }
        guard rawPath.hasPrefix("/") else { throw PathViolation.notAbsolute }

        // 1. No ".." or "." anywhere, before any normalisation.
        let rawComponents = rawPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if rawComponents.contains(where: { $0 == ".." || $0 == "." }) { throw PathViolation.parentTraversal }
        guard !rawComponents.isEmpty else { throw PathViolation.rootPath }

        // 2. Resolve symlinks in the parent folders. The item itself may be a
        //    symlink; then only the link is removed, never its target.
        let standardized = URL(fileURLWithPath: "/" + rawComponents.joined(separator: "/"))
        guard let canonicalParent = PathValidator.realPath(standardized.deletingLastPathComponent()) else {
            throw PathViolation.missing
        }
        let canonical = canonicalParent.appendingPathComponent(standardized.lastPathComponent)

        var info = stat()
        guard lstat(canonical.path, &info) == 0 else { throw PathViolation.missing }
        let isDirectory = (info.st_mode & S_IFMT) == S_IFDIR

        // 3. Never the root, the home folder or any top-level folder.
        let comps = canonical.tidyComponents
        if comps.count <= 1 { throw PathViolation.rootPath }
        let home = PathValidator.realPath(env.home) ?? env.home
        if canonical.isSamePath(as: home) { throw PathViolation.rootPath }
        if canonical.deletingLastPathComponent().isSamePath(as: home) && isDirectory {
            // ~/Library, ~/Documents, ~/Projects and the like are never removed whole.
            throw PathViolation.rootPath
        }

        // 4. Tidy's own history log, and anything that contains it.
        let logDir = PathValidator.realPath(env.logDirectory) ?? env.logDirectory
        if canonical.isSameOrDescendant(of: logDir) || logDir.isSameOrDescendant(of: canonical) {
            throw PathViolation.historyLog
        }

        // 5. The user's exclusion list, including folders that would be swept
        //    up by deleting a parent.
        for exclusion in exclusions {
            let ex = PathValidator.realPath(exclusion) ?? exclusion.standardizedFileURL
            if canonical.isSameOrDescendant(of: ex) || ex.isStrictDescendant(of: canonical) {
                throw PathViolation.excludedByUser
            }
        }

        // 6. Locked everywhere (safety rule 2).
        try checkLocked(canonical, isDirectory: isDirectory, home: home)

        // 7. Context rules.
        switch context {
        case .safeClean, .reviewClean:
            try checkAllowlist(canonical, standardized: standardized)
        case .userPicked:
            try checkUserPicked(canonical, home: home)
        case .appRemoval(let bundleID, let appName):
            try checkAppRemoval(canonical, home: home, bundleID: bundleID, appName: appName)
        case .explorer:
            try checkExplorer(canonical, home: home)
        }

        // 8. Same file as at scan time (safety rule 5).
        if let expectedIdentity {
            guard let now = FileIdentity.of(canonical), now == expectedIdentity else {
                throw PathViolation.identityChanged
            }
        }
        return canonical
    }

    // MARK: Checks

    private func trustedRoots(home: URL) -> [URL] {
        var roots = [home]
        roots.append(PathValidator.realPath(env.userTempDirectory) ?? env.userTempDirectory)
        roots.append(PathValidator.realPath(env.userCacheDirectory) ?? env.userCacheDirectory)
        roots += env.applicationFolders.map { PathValidator.realPath($0) ?? $0 }
        return roots
    }

    private func checkLocked(_ url: URL, isDirectory: Bool, home: URL) throws {
        // System folders, unless the path is inside the user's own home,
        // temp or cache folder, or an Applications folder.
        let trusted = trustedRoots(home: home).contains { url.isStrictDescendant(of: $0) }
        if !trusted {
            for root in PathValidator.systemRoots where url.isSameOrDescendant(of: URL(fileURLWithPath: root)) {
                throw PathViolation.locked("system folder \(root)")
            }
            if !url.isStrictDescendant(of: URL(fileURLWithPath: "/Users")) {
                throw PathViolation.locked("outside the user folders")
            }
        }

        let lowered = url.tidyComponents.map { $0.lowercased() }
        let joined = "/" + lowered.joined(separator: "/")
        for name in PathValidator.lockedComponentNames {
            if name.contains("/") {
                if joined.contains("/" + name + "/") || joined.hasSuffix("/" + name) {
                    throw PathViolation.locked(name)
                }
            } else if lowered.contains(name) {
                throw PathViolation.locked(name)
            }
        }
        for component in lowered {
            if component.hasPrefix(".env") { throw PathViolation.locked("environment file \(component)") }
            if component.hasSuffix(".keychain") || component.hasSuffix(".keychain-db") {
                throw PathViolation.locked("Keychain")
            }
        }
        // Insides of photo, video and music libraries.
        for component in lowered.dropLast() {
            let ext = (component as NSString).pathExtension
            if PathValidator.lockedLibraryExtensions.contains(ext) {
                throw PathViolation.locked("inside a \(ext) library")
            }
        }

        let name = lowered.last ?? ""
        let ext = (name as NSString).pathExtension
        if PathValidator.keyFileNames.contains(name) || PathValidator.keyExtensions.contains(ext) {
            throw PathViolation.locked("key or certificate")
        }
        if !isDirectory && PathValidator.sourceExtensions.contains(ext) {
            throw PathViolation.locked("source code")
        }
        if isDirectory && PathValidator.containsRepository(url) {
            throw PathViolation.locked("a git repository")
        }
    }

    private func checkAllowlist(_ canonical: URL, standardized: URL) throws {
        var matched: AllowedRoot?
        for root in allowlist {
            let rootURL = PathValidator.realPath(root.url) ?? root.url
            if canonical.isStrictDescendant(of: rootURL) { matched = root; break }
        }
        guard let root = matched else {
            // Was it inside before the symlinks were resolved?
            let wasInside = allowlist.contains { standardized.isStrictDescendant(of: $0.url) }
            throw wasInside ? PathViolation.symlinkEscape : PathViolation.outsideAllowlist
        }
        let inPersonal = env.personalFolders.contains { folder in
            canonical.isSameOrDescendant(of: PathValidator.realPath(folder) ?? folder)
        }
        if inPersonal && !root.allowsPersonalFolder { throw PathViolation.personalFolder }
        let below = Array(canonical.tidyComponents.dropFirst((PathValidator.realPath(root.url) ?? root.url).tidyComponents.count))
            .map { $0.lowercased() }
        for forbidden in root.forbiddenComponents where below.contains(forbidden.lowercased()) {
            throw PathViolation.locked("\(forbidden) folder")
        }
    }

    private func checkUserPicked(_ canonical: URL, home: URL) throws {
        let shared = URL(fileURLWithPath: "/Users/Shared")
        let inHome = canonical.isStrictDescendant(of: home)
        guard inHome || canonical.isStrictDescendant(of: shared) else { throw PathViolation.outsideAllowlist }
        if inHome {
            for blocked in ["Library", ".Trash"] {
                if canonical.isSameOrDescendant(of: home.appendingPathComponent(blocked)) {
                    throw PathViolation.outsideAllowlist
                }
            }
        }
        try PathValidator.checkNotInsidePackage(canonical, below: inHome ? home : shared)
    }

    /// ~/Library folders that hold the system's or the user's own data, not
    /// app caches. Never offered in the Explorer.
    static let protectedLibraryFolders: Set<String> = [
        "keychains", "preferences", "mobile documents", "accounts", "mail", "messages", "calendars",
        "reminders", "addressbook", "safari", "photos", "biome", "assistant", "metadata", "identityservices",
        "suggestions", "trial", "cloudstorage", "syncedpreferences", "passes", "cookies", "homekit",
        "sharedfilelists", "knowledge", "intents", "daemon containers", "com.apple.icloud.searchpartyd"
    ]

    private func checkExplorer(_ canonical: URL, home: URL) throws {
        let shared = URL(fileURLWithPath: "/Users/Shared")
        let inHome = canonical.isStrictDescendant(of: home)
        guard inHome || canonical.isStrictDescendant(of: shared) else { throw PathViolation.outsideAllowlist }
        if inHome {
            let trash = home.appendingPathComponent(".Trash")
            if canonical.isSameOrDescendant(of: trash) { throw PathViolation.outsideAllowlist }
            let library = home.appendingPathComponent("Library")
            if canonical.isStrictDescendant(of: library) {
                let below = canonical.tidyComponents.dropFirst(library.tidyComponents.count).map { $0.lowercased() }
                // Never a whole ~/Library folder such as Application Support.
                guard below.count >= 2 else { throw PathViolation.rootPath }
                if PathValidator.protectedLibraryFolders.contains(below[0]) {
                    throw PathViolation.locked("~/Library/\(below[0]) holds your accounts or personal data")
                }
                // Apple's own app data, wherever it sits below ~/Library.
                if below[1].hasPrefix("com.apple.") || below[1].hasPrefix("group.com.apple.") || below[1] == "apple" {
                    throw PathViolation.locked("Apple system data")
                }
            }
        }
        try PathValidator.checkNotInsidePackage(canonical, below: inHome ? home : shared)
    }

    private func checkAppRemoval(_ canonical: URL, home: URL, bundleID: String, appName: String) throws {
        // (a) The .app bundle itself, in an Applications folder.
        for folder in env.applicationFolders {
            let f = PathValidator.realPath(folder) ?? folder
            if canonical.isStrictDescendant(of: f) {
                guard canonical.pathExtension.lowercased() == "app",
                      canonical.tidyComponents.count - f.tidyComponents.count <= 2 else {
                    throw PathViolation.outsideAllowlist
                }
                try PathValidator.checkNotInsidePackage(canonical, below: f)
                return
            }
        }
        // (b) The app's own files under ~/Library.
        let id = bundleID.lowercased()
        let name = appName.lowercased()
        guard id.count >= 3 else { throw PathViolation.outsideAllowlist }
        for sub in PathValidator.appSupportFolders {
            let folder = home.appendingPathComponent(sub)
            guard canonical.isStrictDescendant(of: folder) else { continue }
            let first = canonical.tidyComponents[folder.tidyComponents.count].lowercased()
            let matchesID = first == id || first.hasPrefix(id + ".") || first.hasSuffix("." + id) ||
                first.hasPrefix(id + "_") || first.contains(id)
            let matchesName = name.count >= 3 && (first == name || first == name + ".savedstate")
            if matchesID || matchesName { return }
            throw PathViolation.outsideAllowlist
        }
        throw PathViolation.outsideAllowlist
    }

    // MARK: Helpers

    /// realpath(3), falling back to the deepest existing ancestor so paths
    /// that do not exist yet still compare correctly. Keeps /private, unlike
    /// URL.resolvingSymlinksInPath().
    public static func realPath(_ url: URL) -> URL? {
        var current = url.standardizedFileURL
        var tail: [String] = []
        while true {
            if let resolved = realpath(current.path, nil) {
                defer { free(resolved) }
                var result = URL(fileURLWithPath: String(cString: resolved))
                for component in tail.reversed() { result.appendPathComponent(component) }
                return result
            }
            if current.path == "/" { return nil }
            tail.append(current.lastPathComponent)
            current = current.deletingLastPathComponent()
        }
    }

    /// A directory that is, or holds within two levels, a git repository.
    static func containsRepository(_ url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.appendingPathComponent(".git").path) { return true }
        guard let children = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        for child in children.prefix(500) {
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            if fm.fileExists(atPath: child.appendingPathComponent(".git").path) { return true }
        }
        return false
    }

    static func checkNotInsidePackage(_ url: URL, below base: URL) throws {
        let comps = url.tidyComponents
        let start = base.tidyComponents.count
        guard comps.count - 1 > start else { return }
        var ancestor = base
        for index in start..<(comps.count - 1) {
            ancestor.appendPathComponent(comps[index])
            let ext = ancestor.pathExtension.lowercased()
            if packageExtensions.contains(ext) { throw PathViolation.insidePackage(ancestor.lastPathComponent) }
            if (try? ancestor.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                throw PathViolation.insidePackage(ancestor.lastPathComponent)
            }
        }
    }
}
