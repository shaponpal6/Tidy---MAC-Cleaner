import AppKit
import SwiftUI
import TidyCore

struct DuplicatesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    var body: some View {
        let dm = model.duplicates
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.s)
            header(dm)
            if dm.scanning {
                VStack(spacing: Tokens.Space.s) {
                    ProgressView()
                    Text(dm.progressPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
                    Button("Cancel") { dm.cancel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !dm.scanned {
                EmptyStateView(symbol: "plus.square.on.square", title: "Find duplicate files".tr,
                               color: SidebarSection.duplicates.color,
                               message: "Tidy compares what is inside your files, not their names, and always keeps one copy of each. The oldest copy is suggested to keep. Choose the folders above, then scan.".tr,
                               actionTitle: "Find Duplicates".tr) {
                    dm.scan(minimumMB: model.settings.duplicateMinimumMB, exclusions: model.settings.exclusionURLs)
                }
            } else if dm.groups.isEmpty {
                EmptyStateView(symbol: "checkmark.seal.fill", title: "No duplicates found".tr, color: .green,
                               message: "Every file in these folders is unique. Nothing to clean up here.".tr,
                               actionTitle: "Scan Again".tr, actionSymbol: "arrow.clockwise") {
                    dm.scan(minimumMB: model.settings.duplicateMinimumMB, exclusions: model.settings.exclusionURLs)
                }
            } else {
                HStack(spacing: Tokens.Space.s) {
                    Button("Select All Extra Copies", systemImage: "checkmark.square") { dm.selectAllButKeepers() }
                    Button("Clear", systemImage: "square") { dm.selection = [] }.disabled(dm.selection.isEmpty)
                    Text("One copy of each file is always kept").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                }
                .controlSize(.small).padding(.horizontal, Tokens.Space.s).padding(.bottom, Tokens.Space.xs)
                List {
                    ForEach(dm.groups) { group in
                        Section {
                            ForEach(group.files) { file in fileRow(file, group: group, dm: dm) }
                        } header: {
                            HStack {
                                Text("\(group.files.count) copies of \(group.files.first?.url.lastPathComponent ?? "")")
                                Spacer()
                                Text("\(ByteFormat.string(group.fileSize)) each").monospacedDigit()
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !dm.selection.isEmpty {
                SelectionBar(selectedBytes: dm.selectedBytes, count: dm.selection.count) {
                    Button("Keep Oldest Only") { dm.selectAllButKeepers() }
                    Button("Move to Trash…") { confirming = true }
                        .buttonStyle(.borderedProminent).disabled(dm.working)
                }
            }
        }
        .confirmationDialog("Move \(dm.selection.count) copies to the Trash?", isPresented: $confirming) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { dm.trashSelected(model: model) }
        } message: {
            Text("One copy of every file stays where it is. Tidy checks again that it still matches before moving anything.")
        }
        .alert("Duplicates", isPresented: Binding(get: { dm.errorMessage != nil }, set: { if !$0 { dm.errorMessage = nil } })) {
            Button("OK") { dm.errorMessage = nil }
        } message: { Text(dm.errorMessage ?? "") }
        .alert("Done", isPresented: Binding(get: { dm.lastResult != nil }, set: { if !$0 { dm.lastResult = nil } })) {
            Button("OK") { dm.lastResult = nil }
        } message: {
            if let r = dm.lastResult {
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) copies would move to the Trash."
                              : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count)."))
            }
        }
    }

    private func header(_ dm: DuplicatesModel) -> some View {
        HStack(spacing: Tokens.Space.s) {
            Text("Look in:")
            ForEach(dm.roots, id: \.self) { root in
                HStack(spacing: 2) {
                    Text(root.lastPathComponent)
                    Button { dm.roots.removeAll { $0 == root } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .disabled(dm.roots.count == 1)
                        .accessibilityLabel("Remove \(root.lastPathComponent)")
                        .help("Remove \(root.lastPathComponent)")
                }
                .padding(.horizontal, Tokens.Space.xs).padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
            }
            Button("Add Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                if panel.runModal() == .OK, let url = panel.url, !dm.roots.contains(url) { dm.roots.append(url) }
            }
            Spacer()
            if dm.scanned && !dm.groups.isEmpty {
                Text("\(ByteFormat.string(dm.reclaimable)) in extra copies").foregroundStyle(.secondary).monospacedDigit()
            }
            if dm.scanned && !dm.scanning {
                Button("Scan Again", systemImage: "arrow.clockwise") {
                    dm.scan(minimumMB: model.settings.duplicateMinimumMB, exclusions: model.settings.exclusionURLs)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(Tokens.Space.s)
    }

    private func fileRow(_ file: DuplicateFile, group: DuplicateGroup, dm: DuplicatesModel) -> some View {
        HStack {
            Toggle("", isOn: Binding(get: { dm.selection.contains(file.url) }, set: { _ in dm.toggle(file, in: group) }))
                .labelsHidden()
                .accessibilityLabel("Select \(file.url.lastPathComponent)")
            VStack(alignment: .leading) {
                Text(file.url.path).lineLimit(1).truncationMode(.middle)
                Text(file.modified?.relative ?? "").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if file.url == group.suggestedKeeper?.url {
                Label("Oldest", systemImage: "star").font(.caption).foregroundStyle(.secondary)
            }
            Button { Finder.reveal(file.url) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show in Finder")
                .help("Show in Finder")
        }
    }
}
