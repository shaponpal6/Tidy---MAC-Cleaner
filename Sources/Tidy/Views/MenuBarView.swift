import AppKit
import SwiftUI
import TidyCore

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            if let disk = model.disk {
                HStack(spacing: Tokens.Space.s) {
                    DiskRing(fraction: disk.usedFraction, lineWidth: 6,
                             tint: disk.available < model.settings.lowSpaceThresholdBytes ? Tokens.Palette.review : Tokens.Palette.accent)
                        .frame(width: 40, height: 40)
                    VStack(alignment: .leading) {
                        Text("\(ByteFormat.string(disk.available)) free").font(.headline).monospacedDigit()
                        Text("of \(ByteFormat.string(disk.total))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if disk.available < model.settings.lowSpaceThresholdBytes {
                    Label("Low on space", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Tokens.Palette.review)
                }
            }
            if let live = model.monitor.live {
                if let m = live.memory {
                    LabeledContent("Memory", value: "\(Int(Double(m.used) / Double(max(1, m.total)) * 100))% · \(m.pressureText)")
                }
                if let c = live.cpu { LabeledContent("CPU", value: "\(Int(c.busy * 100))%") }
            }
            if model.isScanning {
                HStack { ProgressView().controlSize(.small); Text("Scanning…") }
            } else if let report = model.report {
                Text("\(ByteFormat.string(report.safelyFreeable)) safe to clean").foregroundStyle(.secondary)
            }
            Divider()
            Button("Scan Now") {
                open(.smartScan)
                if !model.isScanning { model.startScan() }
            }
            .disabled(model.isScanning || model.phase == .cleaning)
            Button("Open Tidy") { open(.dashboard) }
            Button("Performance & Monitor") { open(.performance) }
            Divider()
            Button("Quit Tidy") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .padding(Tokens.Space.s)
        .frame(width: 240)
        .task { await model.refreshDisk() }
    }

    private func open(_ section: SidebarSection) {
        model.selection = section
        openWindow(id: "main")
        NSApp.activate()
    }
}
