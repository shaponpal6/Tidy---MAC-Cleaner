import AppKit
import SwiftUI
import TidyCore

/// Developer leftovers (older Android and Gradle versions, Homebrew, Docker),
/// Time Machine snapshots, and stray files. Nothing is ticked for you.
struct DevToolsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmVersions = false
    @State private var confirmStrays = false
    @State private var pendingAction: ToolAction?

    var body: some View {
        let dev = model.devTools
        @Bindable var bindable = dev
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.m) {
                DryRunBanner()
                if !dev.scanned && !dev.scanning {
                    EmptyStateView(symbol: "wrench.and.screwdriver", title: "Developer extras".tr,
                                   color: SidebarSection.devTools.color,
                                   message: "For people who make apps and websites: finds old Android building tools and files in unusual places, and frees space from Homebrew and Docker. Everything is previewed first and asks before it runs.".tr,
                                   actionTitle: "Scan My Developer Tools".tr) { dev.scan() }
                        .frame(minHeight: 420)
                } else if dev.scanning {
                    ProgressView("Looking…").frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    devDataSection(dev)
                    versionsSection(dev, bindable)
                    actionsSection(dev)
                    snapshotsSection(dev)
                    straysSection(dev, bindable)
                }
            }
            .padding(Tokens.Space.m)
        }
        .toolbar {
            ToolbarItem { Button("Rescan", systemImage: "arrow.clockwise") { dev.scan() }.disabled(dev.scanning) }
        }
        .confirmationDialog("Move \(dev.versionSelection.count) versions to the Trash?", isPresented: $confirmVersions) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { dev.trashVersions(model: model) }
        } message: { Text("They go to the Trash. Android Studio or Gradle downloads a version again if a project needs it.") }
        .confirmationDialog("Move \(dev.selectedStrays.count) items to the Trash?", isPresented: $confirmStrays) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { dev.trashStrays(model: model) }
        } message: { Text("Check each one first. These may be real work saved in the wrong place.") }
        .confirmationDialog(pendingAction?.title ?? "", isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } })) {
            if let action = pendingAction {
                Button(model.settings.dryRun ? "Practice Run".tr : "Run Cleanup".tr, role: .destructive) { dev.run(action, model: model) }
            }
        } message: { Text(pendingAction?.risk ?? "") }
        .alert("Developer Tools", isPresented: Binding(get: { dev.actionMessage != nil }, set: { if !$0 { dev.actionMessage = nil } })) {
            Button("OK") { dev.actionMessage = nil }
        } message: { Text(dev.actionMessage ?? "") }
        .alert("Done", isPresented: Binding(get: { dev.lastResult != nil }, set: { if !$0 { dev.lastResult = nil } })) {
            Button("OK") { dev.lastResult = nil }
        } message: {
            if let r = dev.lastResult {
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) items would move."
                     : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count)\(r.skipped.first.map { ": " + $0.reason } ?? "")."))
            }
        }
    }

    // MARK: Sections

    private func devDataSection(_ dev: DevToolsModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("Databases, servers and logs").font(Tokens.Font.title)
            Text("Tidy only measures these and shows how they grow. It never removes them.")
                .font(.caption).foregroundStyle(.secondary)
            if dev.devData.isEmpty {
                Text("Nothing large found.").foregroundStyle(.secondary)
            }
            ForEach(dev.devData) { item in
                HStack(alignment: .top, spacing: Tokens.Space.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title.tr).font(.callout.weight(.semibold))
                        Text(item.advice.tr).font(.caption).foregroundStyle(.secondary)
                        Text(item.url.path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                        if let command = item.command {
                            HStack {
                                Text(command).font(.caption.monospaced()).textSelection(.enabled)
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(command, forType: .string)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(ByteFormat.string(item.bytes)).font(.headline).monospacedDigit()
                        if let change = item.change, let since = item.since {
                            let date = since.formatted(date: .abbreviated, time: .shortened)
                            if abs(change) < 1_000_000 {
                                Text("No change since \(date)").font(.caption).foregroundStyle(.secondary)
                            } else if change > 0 {
                                Text("Up \(ByteFormat.string(change)) since \(date)").font(.caption).foregroundStyle(.orange)
                            } else {
                                Text("Down \(ByteFormat.string(-change)) since \(date)").font(.caption).foregroundStyle(.green)
                            }
                        }
                    }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                        .controlSize(.small)
                }
                Divider()
            }
        }
    }

    private func versionsSection(_ dev: DevToolsModel, _ b: DevToolsModel) -> some View {
        @Bindable var b = b
        return VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("Old Android building tools").font(Tokens.Font.title)
            if dev.versions.isEmpty {
                Text("No Android building tools found.").foregroundStyle(.secondary)
            } else {
                SelectAllBar(ids: dev.versions.filter { !$0.isNewest }.map(\.url), selection: $b.versionSelection)
                Table(dev.versions) {
                    TableColumn("") { (v: DevVersion) in RowCheck(id: v.url, selection: $b.versionSelection, label: v.version) }
                        .width(24)
                    TableColumn("Component") { (v: DevVersion) in
                        VStack(alignment: .leading) {
                            Text("\(v.group) \(v.version)")
                            Text(v.advice.tr).font(.caption).foregroundStyle(v.isNewest ? .orange : .secondary)
                        }
                    }
                    TableColumn("Size") { Text(ByteFormat.string($0.bytes)).monospacedDigit() }.width(90)
                }
                .frame(height: min(320, CGFloat(dev.versions.count) * 44 + 40))
                HStack {
                    Spacer()
                    Text(ByteFormat.string(dev.selectedVersions.reduce(0) { $0 + $1.bytes })).foregroundStyle(.secondary).monospacedDigit()
                    Button("Move to Trash…") { confirmVersions = true }
                        .buttonStyle(.borderedProminent).disabled(dev.versionSelection.isEmpty || dev.working)
                }
            }
        }.tidyCard()
    }

    private func actionsSection(_ dev: DevToolsModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Text("Free space with your installed tools").font(Tokens.Font.title)
            ForEach(ToolAction.all) { action in
                let p = dev.previews[action.id]
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(action.title.tr).font(.callout.weight(.semibold))
                            Text(action.detail.tr).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if p?.loading == true { ProgressView().controlSize(.small) }
                        Button(p?.loaded == true ? "Preview Again" : "Preview") { dev.preview(action) }
                        Button(dev.runningAction == action.id ? "Running…" : "Run…") { pendingAction = action }
                            .buttonStyle(.borderedProminent)
                            .disabled(p?.loaded != true || p?.available == false || dev.runningAction != nil)
                    }
                    if let note = p?.note { Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.orange) }
                    if let bytes = p?.bytes { Text("Would free about \(ByteFormat.string(bytes))").font(.caption.weight(.semibold)) }
                    if let text = p?.text, !text.isEmpty {
                        DisclosureGroup("Show technical details") {
                            Text(String(text.suffix(1200))).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled).lineLimit(14)
                        }.font(.caption)
                    }
                }
                Divider()
            }
        }.tidyCard()
    }

    private func snapshotsSection(_ dev: DevToolsModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
            Text("Time Machine backup points").font(Tokens.Font.title)
            if dev.snapshots.isEmpty {
                Text("None found. Nothing to remove.").foregroundStyle(.secondary)
            } else {
                Text("\(dev.snapshots.count) local snapshots hold space that macOS frees by itself when needed. Removing them needs an administrator, so Tidy does not do it yet. In Terminal: sudo tmutil deletelocalsnapshots <date>")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(dev.snapshots, id: \.self) { Text($0).font(.caption.monospaced()).textSelection(.enabled) }
            }
        }.tidyCard()
    }

    private func straysSection(_ dev: DevToolsModel, _ b: DevToolsModel) -> some View {
        @Bindable var b = b
        return VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("Files in unusual places").font(Tokens.Font.title)
            if dev.strays.isEmpty {
                Text("Nothing out of place.").foregroundStyle(.secondary)
            } else {
                SelectAllBar(ids: dev.strays.filter(\.canTrash).map(\.url), selection: $b.straySelection)
                Table(dev.strays) {
                    TableColumn("") { (s: StrayItem) in
                        RowCheck(id: s.url, selection: $b.straySelection, label: s.url.lastPathComponent).disabled(!s.canTrash)
                    }
                    .width(24)
                    TableColumn("Item") { (s: StrayItem) in
                        VStack(alignment: .leading) {
                            Label(s.url.path, systemImage: s.isFolder ? "folder" : "doc").lineLimit(1).truncationMode(.middle)
                            Text(s.canTrash ? s.reason : s.reason + " Tidy only shows it. Handle it in Finder.")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    TableColumn("Size") { Text(ByteFormat.string($0.bytes)).monospacedDigit() }.width(90)
                }
                .frame(height: min(360, CGFloat(dev.strays.count) * 52 + 40))
                HStack {
                    Spacer()
                    Button("Move to Trash…") { confirmStrays = true }
                        .buttonStyle(.borderedProminent).disabled(dev.selectedStrays.isEmpty || dev.working)
                }
            }
        }.tidyCard()
    }
}
