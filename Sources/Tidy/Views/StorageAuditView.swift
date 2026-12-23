import AppKit
import SwiftUI
import TidyCore

/// Read-only list of what uses space in ~/Library and the hidden folders of
/// your home, and which app each item belongs to. Nothing here deletes.
struct StorageAuditView: View {
    @Environment(AppModel.self) private var model
    @State private var sortOrder = [KeyPathComparator(\AuditEntry.bytes, order: .reverse)]
    @State private var selection: Set<URL> = []

    var body: some View {
        let audit = model.audit
        VStack(spacing: 0) {
            if audit.scanning {
                VStack(spacing: Tokens.Space.s) {
                    ProgressView()
                    Text(audit.progressPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
                    Button("Cancel") { audit.cancel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !audit.scanned {
                EmptyStateView(symbol: "list.bullet.rectangle.portrait", title: "See where space goes".tr,
                               color: SidebarSection.storageAudit.color,
                               message: "Lists the data apps keep in your Library and hidden folders, with the app each belongs to. It only looks. Nothing is deleted here.".tr,
                               actionTitle: "Start Report".tr) { audit.scan() }
            } else {
                summary(audit)
                filters(audit)
                table(audit)
                hint
            }
        }
        .toolbar {
            ToolbarItem {
                Button("Audit Again", systemImage: "arrow.clockwise") { audit.scan() }
                    .disabled(audit.scanning)
            }
        }
    }

    private func summary(_ audit: AuditModel) -> some View {
        HStack(spacing: Tokens.Space.s) {
            ForEach([AuditStatus.installed, .leftover, .developer, .apple]) { status in
                VStack(alignment: .leading, spacing: 2) {
                    Label(status.displayName, systemImage: status.symbol).font(.caption).foregroundStyle(.secondary)
                    Text(ByteFormat.string(audit.bytes(for: status))).font(.title3.weight(.semibold)).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Tokens.Space.s)
                .background(Tokens.Palette.cardBackground, in: RoundedRectangle(cornerRadius: Tokens.smallRadius))
            }
        }
        .padding([.horizontal, .top], Tokens.Space.s)
    }

    private func filters(_ audit: AuditModel) -> some View {
        @Bindable var audit = audit
        return HStack(spacing: Tokens.Space.s) {
            Picker("Show", selection: $audit.filter) {
                Text("Everything").tag(AuditStatus?.none)
                ForEach(AuditStatus.allCases) { Text($0.displayName).tag(AuditStatus?.some($0)) }
            }
            .fixedSize()
            TextField("Search app or path", text: $audit.search).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
            Spacer()
            Text("\(audit.visible.count) items · \(ByteFormat.string(audit.visibleBytes))")
                .foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(Tokens.Space.s)
    }

    private func table(_ audit: AuditModel) -> some View {
        let rows = audit.visible.sorted(using: sortOrder)
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Belongs to", value: \.owner) { entry in
                Label {
                    VStack(alignment: .leading) {
                        Text(entry.owner).lineLimit(1)
                        Text(entry.url.path).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                } icon: { Image(systemName: entry.status.symbol) }
            }
            TableColumn("Where", value: \.location) { Text($0.location) }
                .width(140)
            TableColumn("Status", value: \.status.displayName) { entry in
                Text(entry.status.displayName)
                    .foregroundStyle(entry.status == .leftover ? Tokens.Palette.review : Color.primary)
            }
            .width(120)
            TableColumn("Size", value: \.bytes) { Text(ByteFormat.string($0.bytes)).monospacedDigit() }
                .width(90)
            TableColumn("Modified") { (entry: AuditEntry) in Text(entry.modified?.relative ?? "—") }
                .width(120)
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            if let url = urls.first {
                Button("Show in Finder") { Finder.reveal(url) }
                Button("Copy Path") { Finder.copy(url.path) }
                Divider()
                Button("Never Scan This (add to exclusions)") {
                    if !model.settings.exclusions.contains(url.path) { model.settings.exclusions.append(url.path) }
                }
            }
        } primaryAction: { urls in
            if let url = urls.first { Finder.reveal(url) }
        }
    }

    private var hint: some View {
        Label("This page never deletes. Leftovers of removed apps can be cleaned from Deep Scan or Apps, after you check and confirm them.",
              systemImage: "info.circle")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Tokens.Space.s)
    }
}
