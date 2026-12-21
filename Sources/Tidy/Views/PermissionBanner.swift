import AppKit
import SwiftUI
import TidyCore

/// Shown above any page whose permissions are missing. Explains why, opens
/// the right System Settings page, and re-checks when the user comes back.
struct PermissionBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.missingPermissions.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                ForEach(model.missingPermissions) { permission in
                    HStack(alignment: .top, spacing: Tokens.Space.s) {
                        Image(systemName: "lock.trianglebadge.exclamationmark").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(permission.title) is off").font(.callout.weight(.semibold))
                            Text(permission.reason).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Turn On…") { NSWorkspace.shared.open(permission.settingsURL) }
                        if permission == .fullDiskAccess {
                            Button("Show Tidy") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        }
                        Button("Check Again") { model.refreshFullDiskAccess() }
                    }
                }
                Text("Tidy notices the change as soon as you switch back to it.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(Tokens.Space.s)
            .background(.orange.opacity(0.12))
        }
    }
}
