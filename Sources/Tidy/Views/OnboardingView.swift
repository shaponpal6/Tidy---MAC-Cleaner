import AppKit
import SwiftUI
import TidyCore

/// The first-run guide: what Tidy does, Full Disk Access, then a first scan.
/// Later "Set Up" buttons open it straight on the access page.
struct OnboardingView: View {
    enum Page: Int { case welcome, access, start }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var page = Page.welcome
    @State private var firstRun = !UserDefaults.standard.bool(forKey: AppModel.welcomeDoneKey)

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            switch page {
            case .welcome: welcome
            case .access: access
            case .start: start
            }
        }
        .padding(Tokens.Space.l)
        .frame(width: 520)
        .onAppear { if !firstRun { page = .access } }
    }

    // MARK: Pages

    @ViewBuilder private var welcome: some View {
        @Bindable var model = model
        header("sparkles", "Welcome to Tidy", "Find out what fills your Mac, and remove only what you choose.")
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            point("hand.raised", "Nothing is ever deleted by itself. Tidy lists, you pick.")
            point("trash", "Your own files go to the Trash, so you can put them back.")
            point("wifi.slash", "Tidy never sends anything off your Mac. It has no network code at all.")
        }
        Picker("Language", selection: $model.settings.guideLanguage) {
            ForEach(GuideLanguage.allCases) { Text($0.displayName).tag($0) }
        }
        .fixedSize()
        .onChange(of: model.settings.guideLanguage) { _, language in AppLanguage.apply(language) }
        HStack {
            if model.settings.guideLanguage.rawValue != AppLanguage.current {
                Button("Restart Tidy to change the language") { AppLanguage.restart() }
            }
            Spacer()
            Button("Continue") { page = .access }.buttonStyle(.tidy).keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var access: some View {
        header("lock.open.display", "Let Tidy see your whole Mac",
               "Without Full Disk Access, Tidy can't measure Mail, Safari and some app caches.")
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            step(1, "Click Open System Settings below.")
            step(2, "In Privacy & Security → Full Disk Access, turn on Tidy.")
            step(3, "If Tidy isn't in the list, click +, then pick Tidy from your Applications folder.")
            step(4, "Come back here. Tidy notices the change by itself.")
        }
        HStack {
            Button("Not now") {
                UserDefaults.standard.set(true, forKey: "onboardingDismissed")
                if firstRun { page = .start } else { dismiss() }
            }
            Spacer()
            if model.hasFullDiskAccess {
                Label("Access granted", systemImage: "checkmark.circle.fill").foregroundStyle(Tokens.Palette.safe)
                Button(firstRun ? "Continue".tr : "Done".tr) { if firstRun { page = .start } else { dismiss() } }.buttonStyle(.tidy)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Check Again") { model.refreshFullDiskAccess() }.buttonStyle(.tidySecondary)
                Button("Open System Settings") { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }.buttonStyle(.tidySecondary)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private var start: some View {
        @Bindable var model = model
        header("magnifyingglass", "Your first scan", "A Quick Scan only looks. It removes nothing.")
        Toggle(isOn: $model.settings.dryRun) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Practice mode")
                Text("Try every button without removing anything. You can turn it off later in Settings.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
        HStack {
            Button("Later") { finish() }.buttonStyle(.tidySecondary)
            Spacer()
            Button("Scan Caches") {
                finish()
                model.selection = .smartScan
                if !model.isScanning { model.startScan() }
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: AppModel.welcomeDoneKey)
        dismiss()
    }

    // MARK: Pieces

    private func header(_ symbol: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: symbol)
                .font(.system(size: 40)).foregroundStyle(Tokens.Palette.accent)
                .frame(width: 52)
            VStack(alignment: .leading) {
                Text(title.tr).font(Tokens.Font.title)
                Text(subtitle.tr).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.xs) {
            Image(systemName: symbol).foregroundStyle(Tokens.Palette.accent).frame(width: 22)
            Text(text.tr).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.xs) {
            Text("\(n)").font(.callout.weight(.semibold)).monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Tokens.Palette.accent.opacity(0.15), in: Circle())
            Text(text.tr).fixedSize(horizontal: false, vertical: true)
        }
    }
}
