import Foundation

/// Everyday wording for what Tidy finds.
extension JunkItem {
    /// The name people see: rows with the same one are grouped.
    public var plainTitle: String { String(localized: "\(title) cache") }

    /// Tells apart rows of one app: the folder's own name.
    public var plainQualifier: String? {
        let name = url.lastPathComponent
        return name.caseInsensitiveCompare(title) == .orderedSame ? nil : name
    }

    /// One short sentence saying what happens if it goes.
    public var plainDetail: String { explanation.ifDeleted }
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
