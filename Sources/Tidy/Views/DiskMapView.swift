import AppKit
import SwiftUI
import TidyCore

struct DiskMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: URL?
    @State private var confirming = false
    @State private var highlighted: URL?

    var body: some View {
        let map = model.diskMap
        VStack(alignment: .leading, spacing: 0) {
            breadcrumb(map)
            Divider()
            HStack(spacing: 0) {
                treemap(map)
                Divider()
                list(map).frame(width: 280)
            }
        }
        .task { if map.nodes.isEmpty { map.load() } }
        .safeAreaInset(edge: .bottom) {
            if !map.selection.isEmpty {
                SelectionBar(selectedBytes: map.selectedBytes, count: map.selection.count) {
                    Button("Move to Trash…") { confirming = true }.buttonStyle(.borderedProminent).disabled(map.working)
                }
            }
        }
        .confirmationDialog("Move \(map.selection.count) items to the Trash?", isPresented: $confirming) {
            Button(model.settings.dryRun ? "Practice Run".tr : "Move to Trash".tr, role: .destructive) { map.trashSelected(model: model) }
        } message: {
            Text(model.settings.dryRun ? "Practice mode is on, so nothing will move."
                 : "\(ByteFormat.string(map.selectedBytes)) goes to the Trash. Tidy refuses system files, source code, git projects, keys and Apple data, and tells you which it skipped.")
        }
        .alert("Done", isPresented: Binding(get: { map.lastResult != nil }, set: { if !$0 { map.lastResult = nil } })) {
            Button("OK") { map.lastResult = nil }
        } message: {
            if let r = map.lastResult {
                let why = r.skipped.first.map { " First skipped: \($0.title) (\($0.reason))." } ?? ""
                Text(r.dryRun ? "Practice run: \(r.entry.items.count) items would move."
                     : String(localized: "Moved \(ByteFormat.string(r.movedToTrash)) to the Trash. Skipped \(r.skipped.count).\(why)"))
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Home", systemImage: "house") { map.go(toFolder: model.env.home) }
                Button("Library", systemImage: "books.vertical") { map.go(toFolder: model.env.homePath("Library")) }
                Button("Whole Disk", systemImage: "internaldrive") { map.goToRoot() }
                Button("Refresh", systemImage: "arrow.clockwise") { map.load(refresh: true) }
            }
        }
    }

    private func breadcrumb(_ map: DiskMapModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.Space.xxs) {
                ForEach(Array(map.path.enumerated()), id: \.offset) { index, url in
                    if index > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    Button(url.path == "/" ? "Macintosh HD" : url.lastPathComponent) { map.go(to: index) }
                        .buttonStyle(.borderless)
                        .disabled(index == map.path.count - 1)
                }
                if map.loading { ProgressView().controlSize(.small).padding(.leading, Tokens.Space.xs) }
            }
            .padding(Tokens.Space.s)
        }
    }

    private func treemap(_ map: DiskMapModel) -> some View {
        GeometryReader { geo in
            let nodes = Array(map.nodes.filter { $0.bytes > 0 }.prefix(80))
            let rects = Treemap.layout(values: nodes.map { Double($0.bytes) },
                                       in: TreemapRect(x: 0, y: 0, width: geo.size.width, height: geo.size.height))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(nodes, rects)), id: \.0.id) { node, rect in
                    tile(node, rect, map)
                }
            }
        }
        .padding(Tokens.Space.xs)
    }

    /// One box of the map. Kept apart so the compiler can type-check it quickly.
    private func tile(_ node: DiskNode, _ rect: TreemapRect, _ map: DiskMapModel) -> some View {
        let color: Color = tileColor(node)
        let fill: Double = hovered == node.url ? 0.55 : 0.35
        let width: CGFloat = max(0, rect.width - 2)
        let height: CGFloat = max(0, rect.height - 2)
        let summary: String = "\(node.name), \(ByteFormat.string(node.bytes))"
        let shape = RoundedRectangle(cornerRadius: 4)
        let box = shape
            .fill(color.opacity(fill))
            .overlay(shape.strokeBorder(color.opacity(0.6), lineWidth: 1))
            .overlay(alignment: .topLeading) {
                if rect.width > 70 && rect.height > 34 { tileName(node) }
            }
            .frame(width: width, height: height)
            .offset(x: rect.x + 1, y: rect.y + 1)
        return box
            .onHover { hovered = $0 ? node.url : nil }
            .onTapGesture { withAnimation(Tokens.Motion.ease(reduceMotion)) { map.open(node) } }
            .help(summary)
            .accessibilityElement()
            .accessibilityLabel(summary)
            .accessibilityAddTraits(node.canOpen ? .isButton : [])
            .accessibilityAction { map.open(node) }
    }

    private func tileName(_ node: DiskNode) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(node.name).font(.caption.weight(.semibold)).lineLimit(1)
            Text(ByteFormat.string(node.bytes)).font(.caption2).monospacedDigit()
        }
        .padding(4)
    }

    private func tileColor(_ node: DiskNode) -> Color {
        node.isDirectory && !node.isPackage ? Tokens.Palette.accent : Color.gray
    }

    private func list(_ map: DiskMapModel) -> some View {
        @Bindable var map = map
        return VStack(alignment: .leading, spacing: 0) {
        SelectAllBar(ids: map.nodes.map(\.url), selection: $map.selection).padding(.top, Tokens.Space.xs)
        List(map.nodes, selection: $highlighted) { node in
            HStack {
                RowCheck(id: node.url, selection: $map.selection, label: node.name)
                Image(systemName: node.canOpen ? "folder" : (node.isPackage ? "shippingbox" : "doc"))
                    .foregroundStyle(.secondary)
                Text(node.name).lineLimit(1)
                Spacer()
                Text(ByteFormat.string(node.bytes)).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { map.open(node) }
            .contextMenu {
                Button("Show in Finder") { Finder.reveal(node.url) }
                Button("Copy Path") { Finder.copy(node.url.path) }
                if node.canOpen { Button("Open") { map.open(node) } }
            }
        }
        .listStyle(.inset)
        // Return opens the highlighted folder, like a double click.
        .onKeyPress(.return) {
            guard let node = map.nodes.first(where: { $0.id == highlighted }), node.canOpen else { return .ignored }
            map.open(node)
            return .handled
        }
        }
    }
}
