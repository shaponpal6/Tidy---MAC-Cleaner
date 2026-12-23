import AppKit
import SwiftUI
import TidyCore

/// Everything in ~/Downloads with hints about what is likely clutter.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false
    @State private var highlighted: Set<URL> = []

    var body: some View {
        let dl = model.downloads
        @Bindable var bindable = dl
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.s)
            if dl.scanning {
                ProgressView("Reading Downloads…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !dl.scanned {
                EmptyStateView(symbol: "arrow.down.circle", title: "Tidy up Downloads".tr,
                               color: SidebarSection.downloads.color,
                               message: "Shows everything in Downloads, with hints for repeated copies, zip files you already opened and old installers. You choose what goes to the Trash.".tr,
                               actionTitle: "Scan Downloads".tr) { dl.scan(exclusions: model.settings.exclusionURLs) }
            } else {
                HStack {
                    Picker("Show", selection: $bindable.filter) {
                        ForEach(DownloadFilter.allCases) { Text($0.title).tag($0) }
                    }.fixedSize()
                    Spacer()
                    Text("\(dl.visible.count) items").foregroundStyle(.secondary).monospacedDigit()
                }.padding(Tokens.Space.s)
                SelectAllBar(ids: dl.visible.map(\.url), selection: $bindable.selection)
                Table(dl.visible, selection: $highlighted) {
                    TableColumn("") { (i: DownloadItem) in RowCheck(id: i.url, selection: $bindable.selection, label: i.url.lastPathComponent) }
                        .width(24)
                    TableColumn("Name") { (i: DownloadItem) in
                        VStack(alignment: .leading) {
                            Label(i.url.lastPathComponent, systemImage: i.isFolder ? "folder" : i.kind.symbol).lineLimit(1)
                            if !i.hints.isEmpty {
                                Text(i.hints.joined(separator: " · ")).font(.caption).foregroundStyle(.orange).lineLimit(1)
                            }
                        }
                    }
                    TableColumn("Size") { Text(ByteFormat.string($0.bytes)).monospacedDigit() }.width(90)
                    TableColumn("Added") { (i: DownloadItem) in Text(i.added?.relative ?? "—") }.width(110)
                }
                .contextMenu(forSelectionType: URL.self) { urls in
                    if let url = urls.first { Button("Show in Finder") { Finder.reveal(url) } }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !dl.selection.isEmpty {
                SelectionBar(selectedBytes: dl.selectedBytes, count: dl.selection.count) {
                    Button("Move to Trash…") { confirming = true }.buttonStyle(.borderedProminent).disabled(dl.working)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Rescan", systemImage: "arrow.clockwise") { dl.scan(exclusions: model.settings.exclusionURLs) }.disabled(dl.scanning)
            }
        }
        .confirmationDialog("Move \(dl.selection.count) items to the Trash?", isPresented: $confirming) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { dl.trashSelected(model: model) }
        } message: {
            Text(model.settings.dryRun ? "Practice mode is on, so nothing will move."
                 : "\(ByteFormat.string(dl.selectedBytes)) goes to the Trash. You can put it back from History or the Trash.")
        }
        .alert("Done", isPresented: Binding(get: { dl.lastResult != nil }, set: { if !$0 { dl.lastResult = nil } })) {
            Button("OK") { dl.lastResult = nil }
        } message: {
            if let r = dl.lastResult {
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) items would move."
                     : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count)."))
            }
        }
    }
}
