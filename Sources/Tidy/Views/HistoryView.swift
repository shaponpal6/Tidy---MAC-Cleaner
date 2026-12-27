import AppKit
import SwiftUI
import TidyCore

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.historyEntries.isEmpty {
                EmptyStateView(symbol: "clock.arrow.circlepath", title: "No history yet".tr,
                               message: "Every clean is recorded here, including practice runs.".tr)
            } else {
                List {
                    TotalsCard(entries: model.historyEntries)
                        .listRowSeparator(.hidden)
                    ForEach(model.historyEntries) { entry in
                        Section {
                            DisclosureGroup {
                                ForEach(entry.items) { item in itemRow(item, entry: entry) }
                            } label: {
                                entryHeader(entry)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .task { await model.loadHistory() }
        .toolbar {
            ToolbarItem {
                Button("Show Log File", systemImage: "doc.text") { Finder.reveal(model.env.historyFile) }
            }
        }
    }

    private func entryHeader(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(entry.origin.displayName).font(.headline)
                if entry.dryRun {
                    Label("Practice run", systemImage: "testtube.2").font(.caption)
                        .padding(.horizontal, 6).background(.quaternary, in: Capsule())
                }
                Spacer()
                Text(entry.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                if !entry.dryRun && entry.items.contains(where: { $0.trashPath != nil && !$0.restored }) {
                    Button { model.putBack(entry) } label: { Label("Put All Back", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(.tidy)
                }
            }
            HStack(spacing: Tokens.Space.m) {
                metric(entry.dryRun ? "Would free".tr : "Actually freed".tr, entry.freedPermanently)
                metric(entry.dryRun ? "Would move to Trash".tr : "Moved to Trash".tr, entry.movedToTrash)
                if let change = entry.measuredFreeChange, !entry.dryRun { metric("Free space change", change) }
                if entry.skippedCount > 0 {
                    Text("Skipped \(entry.skippedCount)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func metric(_ title: String, _ bytes: Int64) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.tr).font(.caption).foregroundStyle(.secondary)
            Text(ByteFormat.string(bytes)).monospacedDigit()
        }
    }

    private func itemRow(_ item: HistoryItem, entry: HistoryEntry) -> some View {
        HStack {
            Image(systemName: item.mode == .permanent ? "trash.slash" : "trash")
                .foregroundStyle(.secondary)
                .help(item.mode == .permanent ? "Deleted for good".tr : "Moved to the Trash".tr)
            VStack(alignment: .leading) {
                Text(item.title)
                Text(item.originalPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(ByteFormat.string(item.bytes)).monospacedDigit()
            if item.restored {
                Label("Put back", systemImage: "arrow.uturn.backward").font(.caption).foregroundStyle(.secondary)
            } else if item.mode == .trash && !entry.dryRun && item.trashPath != nil {
                Button("Put Back") { Task { await model.restore(entry: entry, item: item) } }
                    .buttonStyle(.tidySecondary)
            }
        }
    }
}
