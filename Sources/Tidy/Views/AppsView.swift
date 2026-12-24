import AppKit
import SwiftUI
import TidyCore

struct AppsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmUninstall: InstalledApp?
    @State private var confirmLeftovers = false

    var body: some View {
        let am = model.apps
        @Bindable var bam = am
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.s)
            Picker("View", selection: $bam.tab) {
                ForEach(AppsTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)
            .padding(Tokens.Space.s)
            if am.loading && am.apps.isEmpty {
                ProgressView("Reading apps…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch am.tab {
                case .installed: installed(am)
                case .leftovers: leftovers(am)
                case .loginItems: loginItems(am)
                }
            }
        }
        .task { if am.apps.isEmpty { am.load() } }
        .toolbar { ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { am.load() } } }
        .confirmationDialog("Uninstall \(confirmUninstall?.name ?? "")?",
                            isPresented: Binding(get: { confirmUninstall != nil }, set: { if !$0 { confirmUninstall = nil } }),
                            presenting: confirmUninstall) { app in
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { am.uninstall(app, model: model) }
        } message: { app in
            Text("The app and \(am.relatedSelection.count) related items go to the Trash. You can put them back.")
        }
        .confirmationDialog("Move the selected leftovers to the Trash?", isPresented: $confirmLeftovers) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { am.trashLeftovers(model: model) }
        }
        .alert("Done", isPresented: Binding(get: { am.lastResult != nil }, set: { if !$0 { am.lastResult = nil } })) {
            Button("OK") { am.lastResult = nil }
        } message: {
            if let r = am.lastResult {
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) items would move to the Trash."
                              : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count)."))
            }
        }
    }

    // MARK: Installed

    private func installed(_ am: AppsModel) -> some View {
        @Bindable var am = am
        return HSplitView {
            List(am.filteredApps, selection: Binding(get: { am.selectedApp?.id },
                                                    set: { id in am.select(am.apps.first { $0.id == id }) })) { app in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                        .resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading) {
                        Text(app.name)
                        Text(app.lastUsed.map { String(localized: "Used \($0.relative)") } ?? "Never opened".tr)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(ByteFormat.string(app.bytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                .tag(app.id)
            }
            .searchable(text: $am.search, placement: .toolbar)
            .frame(minWidth: 280)
            appDetail(am).frame(minWidth: 320)
        }
    }

    @ViewBuilder private func appDetail(_ am: AppsModel) -> some View {
        if let app = am.selectedApp {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s) {
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 48, height: 48)
                        VStack(alignment: .leading) {
                            Text(app.name).font(Tokens.Font.title)
                            Text("\(app.bundleID) · \(app.version)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Related files").font(.headline)
                    if am.related.isEmpty { Text("None found.").foregroundStyle(.secondary) }
                    else { SelectAllBar(ids: am.related.map(\.url), selection: Binding(get: { am.relatedSelection }, set: { am.relatedSelection = $0 })) }
                    ForEach(am.related) { file in
                        HStack {
                            Toggle("", isOn: Binding(get: { am.relatedSelection.contains(file.url) },
                                                     set: { on in if on { am.relatedSelection.insert(file.url) } else { am.relatedSelection.remove(file.url) } }))
                                .labelsHidden()
                                .accessibilityLabel("Select \(file.url.lastPathComponent)")
                            VStack(alignment: .leading) {
                                Text(file.kind)
                                Text(file.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(ByteFormat.string(file.bytes)).monospacedDigit()
                        }
                    }
                    let total = app.bytes + am.related.filter { am.relatedSelection.contains($0.url) }.reduce(0) { $0 + $1.bytes }
                    HStack {
                        if !app.canUninstall {
                            Label("Apple apps are part of macOS and can't be removed.", systemImage: "lock").foregroundStyle(.secondary)
                        } else if am.isRunning(app) {
                            Label("Quit \(app.name) first.", systemImage: "pause.circle").foregroundStyle(Tokens.Palette.review)
                        }
                        Spacer()
                        Button("Uninstall (\(ByteFormat.string(total)))…") { confirmUninstall = app }
                            .buttonStyle(.borderedProminent)
                            .disabled(!app.canUninstall || am.isRunning(app))
                    }
                    .padding(.top, Tokens.Space.s)
                }
                .padding(Tokens.Space.m)
            }
        } else {
            EmptyStateView(symbol: "app.badge", title: "Pick an app".tr,
                           message: "Tidy shows the app's caches and settings files, so an uninstall leaves nothing behind.".tr)
        }
    }

    // MARK: Leftovers

    private func leftovers(_ am: AppsModel) -> some View {
        VStack(spacing: 0) {
            if am.leftovers.isEmpty {
                EmptyStateView(symbol: "checkmark.seal.fill", title: "No leftovers".tr, color: .green,
                               message: "No files from removed apps were found.".tr)
            } else {
                SelectAllBar(ids: am.leftovers.flatMap(\.files).map(\.url),
                             selection: Binding(get: { am.leftoverSelection }, set: { am.leftoverSelection = $0 }))
                    .padding(.top, Tokens.Space.xs)
                List {
                    ForEach(am.leftovers) { leftover in
                        Section(leftover.bundleID) {
                            ForEach(leftover.files) { file in
                                HStack {
                                    Toggle("", isOn: Binding(get: { am.leftoverSelection.contains(file.url) },
                                                             set: { on in if on { am.leftoverSelection.insert(file.url) } else { am.leftoverSelection.remove(file.url) } }))
                                        .labelsHidden()
                                        .accessibilityLabel("Select \(file.url.lastPathComponent)")
                                    Text(file.url.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(ByteFormat.string(file.bytes)).monospacedDigit()
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                HStack {
                    Text("These belong to apps that are no longer installed. Check before removing.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Move to Trash…") { confirmLeftovers = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(am.leftoverSelection.isEmpty)
                }
                .padding(Tokens.Space.s)
            }
        }
    }

    // MARK: Login items

    private func loginItems(_ am: AppsModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Toggle("Open Tidy at login", isOn: Binding(get: { am.launchAtLogin }, set: { am.setLaunchAtLogin($0) }))
                Spacer()
                Button("Open Login Items Settings") { NSWorkspace.shared.open(AppInventory.loginItemsSettingsURL) }
            }
            .padding(Tokens.Space.s)
            Text("Tidy only lists background items. Turn them on or off in System Settings.")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, Tokens.Space.s)
            List(am.loginItems) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.label)
                        Text(item.program ?? item.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Text(item.scope).font(.caption).foregroundStyle(.secondary)
                    if item.runsAtLoad { Image(systemName: "power").help("Starts at login") }
                }
                .contextMenu { Button("Show in Finder") { Finder.reveal(URL(fileURLWithPath: item.path)) } }
            }
            .listStyle(.inset)
        }
    }
}
