import AppKit
import SwiftUI
import TidyCore

/// Live memory and CPU, the apps using the most, startup items, and
/// maintenance actions. Honest by design: there is no "RAM booster" here,
/// because macOS manages memory itself. The levers that help are quitting
/// heavy apps, trimming startup items and fixing a specific problem.
struct PerformanceView: View {
    @Environment(AppModel.self) private var model
    @State private var quitCandidate: ProcessUsage?
    @State private var maintenance: MaintenanceAction?

    var body: some View {
        let perf = model.performance
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.m) {
                DryRunBanner()
                gauges(perf)
                HStack(alignment: .top, spacing: Tokens.Space.m) {
                    processCard("Using the most memory", perf.topMemory, perf: perf, byMemory: true)
                    processCard("Using the most CPU", perf.topCPU, perf: perf, byMemory: false)
                }
                startupCard(perf)
                maintenanceCard(perf)
            }
            .padding(Tokens.Space.m)
        }
        .task { perf.start() }
        .onDisappear { perf.stop() }
        .confirmationDialog("Ask \(quitCandidate?.name ?? "") to quit?", isPresented: Binding(get: { quitCandidate != nil }, set: { if !$0 { quitCandidate = nil } })) {
            if let p = quitCandidate { Button("Quit \(p.name)", role: .destructive) { perf.quit(p) } }
        } message: { Text("It is asked to quit normally and can ask you to save first.") }
        .confirmationDialog(maintenance?.title ?? "", isPresented: Binding(get: { maintenance != nil }, set: { if !$0 { maintenance = nil } })) {
            if let a = maintenance { Button(a.needsAdmin ? "Continue to Password" : "Run", role: .destructive) { perf.run(a, model: model) } }
        } message: { Text([maintenance?.whenToUse, maintenance?.warning].compactMap { $0 }.joined(separator: " ")) }
        .alert("Performance", isPresented: Binding(get: { perf.message != nil }, set: { if !$0 { perf.message = nil } })) {
            Button("OK") { perf.message = nil }
        } message: { Text(perf.message ?? "") }
    }

    private func gauges(_ perf: PerformanceModel) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.m) {
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text("Memory").font(Tokens.Font.title)
                if let m = perf.snapshot?.memory {
                    ProgressView(value: Double(m.used), total: Double(max(1, m.total)))
                        .tint(m.pressureLevel >= 4 ? .red : m.pressureLevel == 2 ? .orange : Tokens.Palette.accent)
                    Text("\(ByteFormat.string(Int64(m.used))) of \(ByteFormat.string(Int64(m.total))) in use").monospacedDigit()
                    Text("Pressure: \(m.pressureText) · Compressed \(ByteFormat.string(Int64(m.compressed))) · Swap \(ByteFormat.string(Int64(m.swapUsed)))")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(m.pressureLevel == 1 ? "Memory is fine. A high “used” number is normal: macOS keeps spare memory as cache."
                         : "Memory is under pressure. Quitting the biggest apps below helps most.")
                        .font(.caption).foregroundStyle(.secondary)
                } else { ProgressView() }
            }.tidyCard()
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text("CPU").font(Tokens.Font.title)
                if let c = perf.snapshot?.cpu {
                    ProgressView(value: c.busy).tint(c.busy > 0.85 ? .orange : Tokens.Palette.accent)
                    Text("\(Int(c.busy * 100))% busy").monospacedDigit()
                } else { ProgressView() }
                if let s = perf.snapshot {
                    Text("Load \(String(format: "%.2f", s.loadAverage)) · Heat: \(s.thermal) · Up \(Int(s.uptime / 86_400)) d \(Int(s.uptime.truncatingRemainder(dividingBy: 86_400) / 3600)) h")
                        .font(.caption).foregroundStyle(.secondary)
                    if s.uptime > 14 * 86_400 { Text("This Mac has not restarted for over 2 weeks. A restart clears stuck background work.").font(.caption).foregroundStyle(.orange) }
                }
                Text("Disk health (SMART): \(perf.smart.isEmpty ? "…" : perf.smart)").font(.caption).foregroundStyle(.secondary)
            }.tidyCard()
        }
    }

    private func processCard(_ title: String, _ list: [ProcessUsage], perf: PerformanceModel, byMemory: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text(title).font(Tokens.Font.title)
            ForEach(list) { p in
                HStack {
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Text(byMemory ? ByteFormat.string(Int64(p.memory)) : String(format: "%.0f%%", p.cpu)).monospacedDigit().foregroundStyle(.secondary)
                    if p.appPath != nil { Button("Quit…") { quitCandidate = p }.buttonStyle(.borderless) }
                }
            }
            if list.isEmpty { ProgressView() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func startupCard(_ perf: PerformanceModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("Startup items").font(Tokens.Font.title)
            Text("Programs that start by themselves. You can switch off your own launch agents here (nothing is deleted, switch it back on any time). Other login items are in System Settings.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(perf.startup) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.label).lineLimit(1)
                        Text("\(item.scope)\(item.runsAtLoad ? " · starts at login" : "")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if item.canToggle {
                        Toggle("", isOn: Binding(get: { item.enabled }, set: { perf.setStartup(item, enabled: $0, model: model) }))
                            .labelsHidden()
                    } else {
                        Text("View only").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if perf.startup.isEmpty { Text("None found.").foregroundStyle(.secondary) }
            Button("Open Login Items Settings") { NSWorkspace.shared.open(AppInventory.loginItemsSettingsURL) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func maintenanceCard(_ perf: PerformanceModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("Fix a specific problem").font(Tokens.Font.title)
            Text("Run these only when you have the problem described. They do not make a healthy Mac faster.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(MaintenanceAction.all) { a in
                HStack {
                    VStack(alignment: .leading) {
                        Text(a.title)
                        Text(a.whenToUse).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if a.needsAdmin { Image(systemName: "lock.shield").foregroundStyle(.secondary).help("Needs your password") }
                    Button(perf.busy == a.id ? "Running…" : "Run…") { maintenance = a }.disabled(perf.busy != nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }
}
