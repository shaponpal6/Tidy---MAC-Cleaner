import Foundation

/// A macOS privacy permission Tidy may need before a feature can see everything.
public enum TidyPermission: String, CaseIterable, Sendable, Identifiable {
    case fullDiskAccess
    case desktop, documents, downloads

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fullDiskAccess: "Full Disk Access".tr
        case .desktop: "Desktop folder".tr
        case .documents: "Documents folder".tr
        case .downloads: "Downloads folder".tr
        }
    }

    /// Why Tidy asks, in plain words.
    public var reason: String {
        switch self {
        case .fullDiskAccess: "Lets Tidy measure Mail, Safari, app containers, the Trash and backups. Tidy still asks you before it removes anything.".tr
        case .desktop: "Needed to list large or duplicate files on your Desktop.".tr
        case .documents: "Needed to list large or duplicate files in Documents.".tr
        case .downloads: "Needed to list old installers and big downloads.".tr
        }
    }

    public var settingsURL: URL {
        switch self {
        case .fullDiskAccess: FullDiskAccess.settingsURL
        default: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
        }
    }

    fileprivate var probeFolder: String? {
        switch self {
        case .fullDiskAccess: nil
        case .desktop: "Desktop"
        case .documents: "Documents"
        case .downloads: "Downloads"
        }
    }
}

public enum PermissionStatus: Sendable { case granted, missing }

public enum PermissionCenter {
    /// Checks one permission. Reading a protected folder is also what makes
    /// macOS show its own "allow access" prompt the first time.
    public static func status(_ permission: TidyPermission, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> PermissionStatus {
        if permission == .fullDiskAccess { return FullDiskAccess.isGranted() ? .granted : .missing }
        guard let name = permission.probeFolder else { return .granted }
        let url = home.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return .granted }
        return (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil ? .granted : .missing
    }

    public static func missing(_ needed: [TidyPermission]) -> [TidyPermission] {
        needed.filter { status($0) == .missing }
    }
}
