import SwiftUI
import TidyCore

/// Where the space went: folders apps and tools fill, biggest first.
/// Only caches can be moved to the Trash from here.
struct SpaceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var path: [URL] = []
    @State private var items: [SpaceItem] = []
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Tokens.Space.s) {
                if !path.isEmpty {
                    Button { path.removeLast() } label: { Label("Back", systemImage: "chevron.left") }
                        .buttonStyle(.tidySecondary)
                }
                Text(path.last.map(short) ?? "Where the space went".tr)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            .padding(Tokens.Space.s)
            Text("Only the places apps and tools fill are measured. Your documents, downloads and project folders are not here. The trash button appears only on caches.")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, Tokens.Space.s)
            List(items) { row($0).transition(.asymmetric(insertion: .opacity, removal: .move(edge: .trailing))) }
                .listStyle(.inset)
                .animation(Tokens.Motion.spring(reduceMotion), value: items)
        }
        .task(id: Load(folder: path.last, version: model.removalCount)) {
            loading = true
            items = []
            let map = SpaceMap(env: model.env)
            let folder = path.last
            let found = await Task.detached(priority: .userInitiated) { await map.items(in: folder) }.value
            if Task.isCancelled { return }
            items = found
            loading = false
        }
    }

    private struct Load: Equatable { let folder: URL?; let version: Int }

    private func short(_ url: URL) -> String {
        url.path.replacingOccurrences(of: model.env.home.path, with: "~")
    }

    private func row(_ item: SpaceItem) -> some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: item.isFolder ? "folder.fill" : "doc").foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(path.isEmpty ? short(item.url) : item.url.lastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                if let cache = item.cache {
                    Text(cache.blockedReason?.tr ?? "Cache".tr).font(.caption)
                        .foregroundStyle(cache.blockedReason == nil ? Color.green : Tokens.Palette.review)
                }
            }
            Spacer()
            SizePill(bytes: item.bytes)
            if item.isFolder && item.url.pathExtension != "app" {
                Button("Open") { path.append(item.url) }.buttonStyle(.tidySecondary)
            }
            Button { Finder.reveal(item.url) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.tidyIcon).help("Show in Finder").accessibilityLabel("Show in Finder")
            if let cache = item.cache {
                TrashButton(items: [cache])
            }
        }
        .padding(.vertical, 2)
    }
}

/// Asks, then moves caches to the Trash.
struct TrashButton: View {
    @Environment(AppModel.self) private var model
    let items: [JunkItem]

    var body: some View {
        let ready = items.filter(\.isCleanable)
        Button { model.trashRequest = TrashRequest(items: ready) } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.tidyIcon(Tokens.Palette.danger))
        .disabled(ready.isEmpty)
        .help(ready.isEmpty ? "Quit the app first".tr : "Move to Trash".tr)
        .accessibilityLabel("Move to Trash")
    }
}
