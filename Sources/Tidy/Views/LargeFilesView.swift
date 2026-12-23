import AppKit
import QuickLook
import SwiftUI
import TidyCore

struct LargeFilesView: View {
    @Environment(AppModel.self) private var model
    @State private var sortOrder = [KeyPathComparator(\LargeFile.bytes, order: .reverse)]
    @State private var previewURL: URL?
    @State private var confirming = false
    @State private var highlighted: Set<URL> = []

    var body: some View {
        let lf = model.largeFiles
        @Bindable var bindable = lf
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.s)
            if lf.scanned && !lf.scanning { filters(bindable) }
            if lf.scanning {
                VStack(spacing: Tokens.Space.s) {
                    ProgressView()
                    Text(lf.progressPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
                    Button("Cancel") { lf.cancel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !lf.scanned {
                EmptyStateView(symbol: "doc.text.magnifyingglass", title: "Find big files".tr,
                               color: SidebarSection.largeFiles.color,
                               message: "Finds large videos, zip files, disk images and other big files, plus the downloaded libraries inside your projects (like node_modules). Your project files themselves are never listed. You pick what goes, and it goes to the Trash.".tr,
                               actionTitle: "Scan for Big Files".tr) { lf.scan(exclusions: model.settings.exclusionURLs) }
            } else {
                SelectAllBar(ids: lf.visible.map(\.url), selection: $bindable.selection)
                table(bindable)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !lf.selection.isEmpty {
                SelectionBar(selectedBytes: lf.selectedBytes, count: lf.selection.count) {
                    Button("Move to Trash…") { confirming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(lf.working)
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Rescan", systemImage: "arrow.clockwise") { lf.scan(exclusions: model.settings.exclusionURLs) }
                    .disabled(lf.scanning)
            }
        }
        .quickLookPreview($previewURL)
        .confirmationDialog("Move \(lf.selection.count) files to the Trash?", isPresented: $confirming) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { lf.trashSelected(model: model) }
        } message: {
            Text(model.settings.dryRun
                 ? "Practice mode is on, so nothing will move."
                 : "\(ByteFormat.string(lf.selectedBytes)) goes to the Trash. You can put it back from History or the Trash.")
        }
        .alert("Done", isPresented: Binding(get: { lf.lastResult != nil }, set: { if !$0 { lf.lastResult = nil } })) {
            Button("OK") { lf.lastResult = nil }
        } message: {
            if let r = lf.lastResult {
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) files would move to the Trash."
                              : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count)."))
            }
        }
    }

    private func filters(_ lf: LargeFilesModel) -> some View {
        @Bindable var lf = lf
        return HStack(spacing: Tokens.Space.s) {
            Picker("Size", selection: $lf.sizeFilter) {
                ForEach(SizeFilter.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()
            Picker("Age", selection: $lf.age) {
                ForEach(AgeFilter.allCases) { Text($0.displayName).tag($0) }
            }
            .fixedSize()
            Menu("Kinds (\(lf.kinds.count))") {
                ForEach(FileKind.allCases) { kind in
                    Toggle(isOn: Binding(get: { lf.kinds.contains(kind) },
                                         set: { on in if on { lf.kinds.insert(kind) } else { lf.kinds.remove(kind) } })) {
                        Label(kind.displayName, systemImage: kind.symbol)
                    }
                }
            }
            .fixedSize()
            TextField("Search names", text: $lf.search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            Spacer()
            Text("\(lf.visible.count) files").foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(Tokens.Space.s)
    }

    private func table(_ lf: LargeFilesModel) -> some View {
        @Bindable var lf = lf
        let rows = lf.visible.sorted(using: sortOrder)
        return Table(rows, selection: $highlighted, sortOrder: $sortOrder) {
            TableColumn("") { (file: LargeFile) in RowCheck(id: file.url, selection: $lf.selection, label: file.displayName) }
                .width(24)
            TableColumn("Name", value: \.displayName) { file in
                Label {
                    VStack(alignment: .leading) {
                        Text(file.displayName).lineLimit(1)
                        Text(file.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                } icon: { Image(systemName: file.kind.symbol) }
            }
            TableColumn("Size", value: \.bytes) { Text(ByteFormat.string($0.bytes)).monospacedDigit() }
                .width(90)
            TableColumn("Kind", value: \.kind.displayName) { Text($0.kind.displayName) }
                .width(100)
            TableColumn("Modified") { (file: LargeFile) in Text(file.modified?.relative ?? "—") }
                .width(120)
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            if let url = urls.first {
                Button("Quick Look") { previewURL = url }
                Button("Show in Finder") { Finder.reveal(url) }
                Button("Copy Path") { Finder.copy(url.path) }
            }
        } primaryAction: { urls in
            previewURL = urls.first
        }
        .onKeyPress(.space) {
            previewURL = highlighted.first
            return .handled
        }
    }
}
