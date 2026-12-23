import AppKit
import SwiftUI
import TidyCore

/// Big folders that apps keep in ~/Library, including ones Tidy has no rule
/// for. Nothing is ticked for you. Choosing and confirming is always yours.
struct AppDataView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false
    @State private var highlighted: Set<URL> = []

    var body: some View {
        let data = model.appData
        @Bindable var bindable = data
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.s)
            if data.scanning {
                VStack(spacing: Tokens.Space.s) {
                    ProgressView()
                    Text(data.progressPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
                    Button("Cancel") { data.cancel() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !data.scanned {
                EmptyStateView(symbol: "externaldrive.badge.person.crop", title: "Find what apps are storing".tr,
                               color: SidebarSection.appData.color,
                               message: String(localized: "Shows apps that keep more than \(model.settings.appDataMinimumMB) MB of data on your Mac, even apps you deleted long ago. Everything goes to the Trash first, so you can undo it."),
                               actionTitle: "Look for Hidden App Data".tr) { data.scan(settings: model.settings) }
            } else {
                HStack {
                    Text("\(data.entries.count) apps' data · \(ByteFormat.string(data.totalBytes))").foregroundStyle(.secondary)
                    Spacer()
                    TextField("Search", text: $bindable.search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                }.padding(Tokens.Space.s)
                SelectAllBar(ids: data.visible.map(\.url), selection: $bindable.selection)
                Table(data.visible, selection: $highlighted) {
                    TableColumn("") { (i: AppDataEntry) in RowCheck(id: i.url, selection: $bindable.selection, label: i.name) }
                        .width(24)
                    TableColumn("What") { (e: AppDataEntry) in
                        VStack(alignment: .leading) {
                            Text(e.ownerName ?? PlainLanguage.appName(e.name)).font(.body.weight(.medium)).lineLimit(1)
                            Text("\(PlainLanguage.location(e.location)) · \(e.advice)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    TableColumn("Size") { Text(ByteFormat.string($0.bytes)).monospacedDigit() }.width(90)
                    TableColumn("Changed") { (e: AppDataEntry) in Text(e.lastModified?.relative ?? "—") }.width(110)
                }
                .contextMenu(forSelectionType: URL.self) { urls in
                    if let url = urls.first { Button("Show in Finder") { Finder.reveal(url) } }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !data.selection.isEmpty {
                SelectionBar(selectedBytes: data.selectedBytes, count: data.selection.count) {
                    Button("Move to Trash…") { confirming = true }.buttonStyle(.borderedProminent).disabled(data.working)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Rescan", systemImage: "arrow.clockwise") { data.scan(settings: model.settings) }.disabled(data.scanning)
            }
        }
        .confirmationDialog("Move \(data.selection.count) folders to the Trash?", isPresented: $confirming) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { data.trashSelected(model: model) }
        } message: {
            Text(model.settings.dryRun ? "Practice mode is on, so nothing will move."
                 : "\(ByteFormat.string(data.selectedBytes)) goes to the Trash. Quit the apps first. Apps may reset their settings or sign you out.")
        }
        .alert("Done", isPresented: Binding(get: { data.lastResult != nil }, set: { if !$0 { data.lastResult = nil } })) {
            Button("OK") { data.lastResult = nil }
        } message: {
            if let r = data.lastResult {
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) folders would move."
                     : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count)\(r.skipped.first.map { ": " + $0.reason } ?? "")."))
            }
        }
    }
}
