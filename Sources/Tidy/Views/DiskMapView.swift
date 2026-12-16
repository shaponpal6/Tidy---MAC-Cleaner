import AppKit
import SwiftUI
import TidyCore

struct DiskMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: URL?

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
        .toolbar {
            ToolbarItemGroup {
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
                    let color = tileColor(node)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(color.opacity(hovered == node.url ? 0.55 : 0.35))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.6), lineWidth: 1))
                        .overlay(alignment: .topLeading) {
                            if rect.width > 70 && rect.height > 34 {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(node.name).font(.caption.weight(.semibold)).lineLimit(1)
                                    Text(ByteFormat.string(node.bytes)).font(.caption2).monospacedDigit()
                                }
                                .padding(4)
                            }
                        }
                        .frame(width: max(0, rect.width - 2), height: max(0, rect.height - 2))
                        .offset(x: rect.x + 1, y: rect.y + 1)
                        .onHover { hovered = $0 ? node.url : nil }
                        .onTapGesture { withAnimation(Tokens.Motion.ease(reduceMotion)) { map.open(node) } }
                        .help("\(node.name): \(ByteFormat.string(node.bytes))")
                        .accessibilityElement()
                        .accessibilityLabel("\(node.name), \(ByteFormat.string(node.bytes))")
                        .accessibilityAddTraits(node.canOpen ? .isButton : [])
                }
            }
        }
        .padding(Tokens.Space.xs)
    }

    private func tileColor(_ node: DiskNode) -> Color {
        node.isDirectory && !node.isPackage ? Tokens.Palette.accent : Color.gray
    }

    private func list(_ map: DiskMapModel) -> some View {
        List(map.nodes) { node in
            HStack {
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
                if node.canOpen { Button("Open") { map.open(node) } }
            }
        }
        .listStyle(.inset)
    }
}
