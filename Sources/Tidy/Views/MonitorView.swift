import Charts
import SwiftUI
import TidyCore

/// Tracking: what grew on the disk, free-space trend and live numbers.
/// Everything here only measures; nothing is changed or deleted.
struct MonitorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let monitor = model.monitor
        @Bindable var b = model
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.m) {
                trendCard
                growthCard(monitor)
                VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                    header("bell.badge", .red, "Alerts".tr, "Gentle notifications, never any action".tr)
                    Toggle("Tell me when something needs attention", isOn: $b.settings.alertsEnabled)
                    Toggle("Show live memory and CPU in the menu bar", isOn: $b.settings.menuBarLiveStats)
                    Text("Alerts are only notifications, at most one per kind every 12 hours: memory pressure for about 10 minutes, free space dropping by 5 GB in a day, a hot Mac, no restart for 3 weeks. Tidy never quits apps or removes anything by itself.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .tidyCard()
            }
            .padding(Tokens.Space.m)
        }
        .task { await model.refreshDisk() }
    }

    private func header(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: Tokens.Space.s) {
            IconTile(symbol: symbol, color: color, size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text(title.tr).font(Tokens.Font.title)
                Text(subtitle.tr).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            header("chart.line.uptrend.xyaxis", .green, "Free space over time".tr, "Tidy writes down your free space once a day".tr)
            if let now = model.disk {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(ByteFormat.string(now.available)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("free right now").foregroundStyle(.secondary)
                }
            }
            Chart(model.freeSpaceSamples) { s in
                if model.freeSpaceSamples.count > 1 {
                    AreaMark(x: .value("Day", s.day, unit: .day), y: .value("Free GB", ByteFormat.gigabytes(s.available)))
                        .foregroundStyle(.linearGradient(colors: [Tokens.Palette.accent.opacity(0.35), Tokens.Palette.accent.opacity(0.02)],
                                                         startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", s.day, unit: .day), y: .value("Free GB", ByteFormat.gigabytes(s.available)))
                        .foregroundStyle(Tokens.Palette.accent).interpolationMethod(.catmullRom)
                }
                PointMark(x: .value("Day", s.day, unit: .day), y: .value("Free GB", ByteFormat.gigabytes(s.available)))
                    .foregroundStyle(Tokens.Palette.accent)
            }
            .chartYAxisLabel("GB free")
            .frame(height: 150)
            if model.freeSpaceSamples.count < 2 {
                Text("Only one day is recorded so far. The line appears from tomorrow on.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let first = model.freeSpaceSamples.first, let last = model.freeSpaceSamples.last, first.day != last.day {
                let delta = last.available - first.available
                Label(delta >= 0 ? String(localized: "Up \(ByteFormat.string(delta)) since \(first.day.formatted(date: .abbreviated, time: .omitted))")
                      : String(localized: "Down \(ByteFormat.string(-delta)) since \(first.day.formatted(date: .abbreviated, time: .omitted))"),
                      systemImage: delta >= 0 ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill")
                    .font(.callout).foregroundStyle(delta >= 0 ? Color.green : Color.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func growthCard(_ monitor: MonitorModel) -> some View {
        @Bindable var monitor = monitor
        return VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                header("arrow.up.right.circle", .orange, "What is growing".tr, "Folders that got bigger, found by comparing measurements".tr)
                Spacer()
                if monitor.measuring {
                    ProgressView().controlSize(.small)
                    Text("Measuring \(monitor.progress.0)/\(monitor.progress.1)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Measure Now", systemImage: "scope") { monitor.measure(model: model) }
                        .buttonStyle(.borderedProminent)
                }
            }
            if monitor.snapshots.count >= 2 {
                Picker("Compare with", selection: $monitor.compareWithPrevious) {
                    Text("First measurement").tag(false)
                    Text("Previous measurement").tag(true)
                }
                .pickerStyle(.segmented).frame(maxWidth: 360)
            }
            if let c = monitor.change {
                Text("Compared with \(c.from.formatted(date: .abbreviated, time: .shortened)):").foregroundStyle(.secondary)
                if c.items.isEmpty {
                    Label("Nothing changed by more than 50 MB.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                ForEach(c.items.prefix(15)) { item in
                    HStack(spacing: Tokens.Space.s) {
                        IconTile(symbol: "folder.fill", color: item.delta >= 0 ? .orange : .green, size: 28)
                        VStack(alignment: .leading) {
                            Text(URL(fileURLWithPath: item.path).lastPathComponent).lineLimit(1)
                            Text(item.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text((item.delta >= 0 ? "+" : "−") + ByteFormat.string(abs(item.delta)))
                            .font(.callout.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(item.delta >= 0 ? Color.orange : Color.green)
                        Button("Show") { model.diskMap.go(toFolder: URL(fileURLWithPath: item.path)); model.selection = .diskMap }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            } else if !monitor.measuring {
                Text(monitor.snapshots.isEmpty
                     ? "No measurement yet. Press Measure Now (it takes a minute or two). Measure again later, even today, to see what grew.".tr
                     : "One measurement saved. Press Measure Now again later, even today, and Tidy shows what changed. Tidy also measures once a day by itself.".tr)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }
}
