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

    // MARK: Gauges

    private func gauges(_ perf: PerformanceModel) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.m) {
            gaugeCard(title: "Memory", symbol: "memorychip", color: .purple,
                      fraction: perf.snapshot?.memory.map { Double($0.used) / Double(max(1, $0.total)) },
                      tint: (perf.snapshot?.memory?.pressureLevel ?? 1) >= 4 ? .red : (perf.snapshot?.memory?.pressureLevel ?? 1) == 2 ? .orange : .purple) {
                if let m = perf.snapshot?.memory {
                    Text("\(ByteFormat.string(Int64(m.used))) of \(ByteFormat.string(Int64(m.total))) in use").font(.headline).monospacedDigit()
                    Text(m.pressureLevel == 1 ? "Memory is healthy. A high number is normal: macOS keeps spare memory as a speed-up.".tr
                         : "Memory is under pressure. Closing the biggest apps below helps most.".tr)
                        .font(.callout).foregroundStyle(.secondary)
                    Text("Compressed \(ByteFormat.string(Int64(m.compressed))) · Swap \(ByteFormat.string(Int64(m.swapUsed)))")
                        .font(.caption).foregroundStyle(.tertiary)
                } else { ProgressView() }
            }
            gaugeCard(title: "Processor", symbol: "cpu", color: .blue,
                      fraction: perf.snapshot?.cpu?.busy, tint: (perf.snapshot?.cpu?.busy ?? 0) > 0.85 ? .orange : .blue) {
                if let s = perf.snapshot, let cpu = s.cpu {
                    Text("\(Int(cpu.busy * 100))% busy").font(.headline).monospacedDigit()
                    Text("Heat: \(s.thermal) · Running for \(Int(s.uptime / 86_400)) d \(Int(s.uptime.truncatingRemainder(dividingBy: 86_400) / 3600)) h")
                        .font(.callout).foregroundStyle(.secondary)
                    if s.uptime > 14 * 86_400 {
                        Label("Not restarted for over 2 weeks. A restart clears stuck background work.", systemImage: "arrow.clockwise.circle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else { ProgressView() }
                Label("Disk health: \(perf.smart.isEmpty ? "checking…" : perf.smart)", systemImage: "internaldrive")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func gaugeCard<Content: View>(title: String, symbol: String, color: Color, fraction: Double?, tint: Color,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: Tokens.Space.m) {
            ZStack {
                DiskRing(fraction: fraction ?? 0, lineWidth: 10, tint: tint)
                VStack(spacing: 0) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(color)
                    Text(fraction.map { "\(Int($0 * 100))%" } ?? "…").font(.title3.weight(.bold).monospacedDigit())
                }
            }
            .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(title.tr).font(Tokens.Font.title)
                content()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func sectionHeader(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String? = nil) -> some View {
        HStack(spacing: Tokens.Space.s) {
            IconTile(symbol: symbol, color: color, size: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text(title.tr).font(Tokens.Font.title)
                if let subtitle { Text(subtitle.tr).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    /// A real button with its own background, so it is always visible.
    private func pillButton(_ title: String, tint: Color = .red, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.tr).font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 5)
                .foregroundStyle(tint)
                .background(Capsule().fill(tint.opacity(0.14)))
                .overlay(Capsule().strokeBorder(tint.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }

    private func processCard(_ title: String, _ list: [ProcessUsage], perf: PerformanceModel, byMemory: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            sectionHeader(byMemory ? "memorychip".tr : "cpu".tr, byMemory ? .purple : .blue, title,
                          byMemory ? "Close an app you are not using to free memory".tr : "Apps keeping the processor busy".tr)
            ForEach(list) { p in
                HStack(spacing: Tokens.Space.s) {
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Text(byMemory ? ByteFormat.string(Int64(p.memory)) : String(format: "%.0f%%", p.cpu))
                        .monospacedDigit().foregroundStyle(.secondary)
                    if p.appPath != nil {
                        pillButton("Quit") { quitCandidate = p }
                    } else {
                        Text("System").font(.caption).foregroundStyle(.tertiary).frame(width: 54)
                    }
                }
                .padding(.vertical, 2)
                Divider().opacity(0.5)
            }
            if list.isEmpty { ProgressView() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func startupCard(_ perf: PerformanceModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            sectionHeader("power".tr, .green, "Apps that start with your Mac".tr,
                          "Switch off the ones you do not need. Nothing is deleted. Switch it back on any time.".tr)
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
                            .accessibilityLabel("Start \(item.label) at login")
                    } else {
                        Text("View only").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Divider().opacity(0.5)
            }
            if perf.startup.isEmpty { Text("Nothing found.").foregroundStyle(.secondary) }
            Button("Open Login Items Settings", systemImage: "gearshape") { NSWorkspace.shared.open(AppInventory.loginItemsSettingsURL) }
                .buttonStyle(.tidySecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func maintenanceCard(_ perf: PerformanceModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            sectionHeader("wrench.adjustable", .orange, "Fix a specific problem".tr,
                          "Use these only when you have the problem described. They do not speed up a healthy Mac.".tr)
            ForEach(MaintenanceAction.all) { a in
                HStack {
                    VStack(alignment: .leading) {
                        Text(a.title.tr)
                        Text(a.whenToUse.tr).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if a.needsAdmin { Image(systemName: "lock.shield").foregroundStyle(.secondary).help("Needs your password") }
                    Button(perf.busy == a.id ? "Running…" : "Run…") { maintenance = a }
                        .buttonStyle(.tidySecondary).disabled(perf.busy != nil)
                }
                Divider().opacity(0.5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }
}
