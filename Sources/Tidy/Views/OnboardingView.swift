import AppKit
import SwiftUI
import TidyCore

/// Explains Full Disk Access and walks the user to the right settings page.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack(spacing: Tokens.Space.s) {
                Image(systemName: "lock.open.display")
                    .font(.system(size: 40)).foregroundStyle(Tokens.Palette.accent)
                VStack(alignment: .leading) {
                    Text("Let Tidy see your whole Mac").font(Tokens.Font.title)
                    Text("Without Full Disk Access, Tidy can't measure Mail, Safari and some app caches.")
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                step(1, "Click Open System Settings below.")
                step(2, "In Privacy & Security → Full Disk Access, turn on Tidy.")
                step(3, "If Tidy isn't in the list, click +, then pick Tidy from your Applications folder.")
                step(4, "Come back here. Tidy notices the change by itself.")
            }
            Text("Tidy never sends anything off your Mac. It has no network code at all.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Not now") {
                    UserDefaults.standard.set(true, forKey: "onboardingDismissed")
                    dismiss()
                }
                Spacer()
                if model.hasFullDiskAccess {
                    Label("Access granted", systemImage: "checkmark.circle.fill").foregroundStyle(Tokens.Palette.safe)
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Check Again") { model.refreshFullDiskAccess() }
                    Button("Open System Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Tokens.Space.l)
        .frame(width: 520)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.xs) {
            Text("\(n)").font(.callout.weight(.semibold)).monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Tokens.Palette.accent.opacity(0.15), in: Circle())
            Text(text)
        }
    }
}
