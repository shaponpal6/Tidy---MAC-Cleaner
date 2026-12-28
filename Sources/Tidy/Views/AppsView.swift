import SwiftUI
import TidyCore

struct AppsView: View {
    @Environment(AppModel.self) private var model
    @State private var apps: [RemovableApp] = []
    @State private var measured: Set<String> = []
    @State private var asking: RemovableApp?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Removing an app moves it and its caches to the Trash. Your documents and the app's settings and data stay. Apple's own apps are not listed.")
                .font(.caption).foregroundStyle(.secondary).padding(Tokens.Space.s)
            List(apps) { app in
                HStack(spacing: Tokens.Space.s) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.body.weight(.medium))
                        if measured.contains(app.id) && app.cacheBytes > 0 {
                            Text("Caches: \(ByteFormat.string(app.cacheBytes))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if measured.contains(app.id) { SizePill(bytes: app.bytes + app.cacheBytes) } else { ProgressView().controlSize(.small) }
                    Button { Finder.reveal(app.url) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.tidyIcon).help("Show in Finder").accessibilityLabel("Show in Finder")
                    Button { asking = app } label: { Label("Uninstall", systemImage: "trash") }
                        .buttonStyle(.tidy(.secondary, tint: Tokens.Palette.danger))
                        .disabled(!measured.contains(app.id))
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
        .task(id: model.removalCount) { await load() }
        .confirmationDialog(asking.map { String(localized: "Move \($0.name) to the Trash?") } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            presenting: asking) { app in
            Button("Move to Trash", role: .destructive) { model.uninstall(app) }
            Button("Cancel", role: .cancel) {}
        } message: { app in
            Text("The app (\(ByteFormat.string(app.bytes))) and its caches (\(ByteFormat.string(app.cacheBytes))) go to the Trash. You can put them back from History.")
        }
    }

    private func load() async {
        let tool = Uninstaller(env: model.env, history: model.history)
        apps = await Task.detached { tool.apps() }.value
        measured = []
        for app in apps {
            let full = await Task.detached(priority: .userInitiated) { tool.measured(app) }.value
            if Task.isCancelled { return }
            if let index = apps.firstIndex(where: { $0.id == full.id }) { apps[index] = full }
            measured.insert(full.id)
        }
    }
}
