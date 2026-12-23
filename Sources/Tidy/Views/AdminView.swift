import SwiftUI
import TidyCore

/// Cleanups that need administrator rights. Tidy never keeps those rights:
/// macOS asks for your password or Touch ID each time you press the button.
struct AdminView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    var body: some View {
        let admin = model.admin
        @Bindable var b = admin
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.s)
            if admin.scanning {
                ProgressView("Looking in system folders…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !admin.scanned {
                EmptyStateView(symbol: "lock.shield", title: "System files".tr, color: SidebarSection.admin.color,
                               message: "Shows temporary files and logs shared by every user of this Mac, old macOS updates and Time Machine backup points. Looking needs no password. Removing asks for your password or Touch ID each time. Apple's own files are never listed.".tr,
                               actionTitle: "Look at System Files".tr) { admin.scan() }
            } else {
                HStack {
                    Text("\(admin.items.count) items · \(ByteFormat.string(admin.totalBytes))").foregroundStyle(.secondary)
                    Spacer()
                    Toggle("Also free purgeable memory cache (purge)", isOn: $b.alsoPurge)
                }.padding(Tokens.Space.s)
                SelectAllBar(ids: admin.items.map(\.id), selection: $b.selection)
                Table(admin.items) {
                    TableColumn("") { (i: AdminItem) in RowCheck(id: i.id, selection: $b.selection, label: i.name) }
                        .width(24)
                    TableColumn("Item") { (i: AdminItem) in
                        VStack(alignment: .leading) {
                            Text(i.name).lineLimit(1)
                            Text("\(i.kind.title). \(i.kind.advice)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    TableColumn("Size") { (i: AdminItem) in Text(i.kind == .snapshot ? "n/a" : ByteFormat.string(i.bytes)).monospacedDigit() }.width(90)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !admin.selection.isEmpty || admin.alsoPurge {
                SelectionBar(selectedBytes: admin.selectedBytes, count: admin.selection.count) {
                    Button("Remove…") { confirming = true }
                        .buttonStyle(.borderedProminent).disabled(admin.running)
                }
            }
        }
        .toolbar {
            ToolbarItem { Button("Rescan", systemImage: "arrow.clockwise") { admin.scan() }.disabled(admin.scanning) }
        }
        .confirmationDialog("Remove \(admin.selection.count) system items for good?", isPresented: $confirming) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Continue to Password".tr, role: .destructive) { admin.run(model: model) }
        } message: {
            Text("These are deleted permanently, not moved to the Trash. macOS will ask for your password or Touch ID next.")
        }
        .alert("System cleanup", isPresented: Binding(get: { admin.message != nil }, set: { if !$0 { admin.message = nil } })) {
            Button("OK") { admin.message = nil }
        } message: { Text(admin.message ?? "") }
    }
}
