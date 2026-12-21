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
                    Text("Alerts").font(Tokens.Font.title)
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

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Text("Free space, last 30 days").font(Tokens.Font.title)
            if model.freeSpaceSamples.count < 2 {
                Text("Tidy records free space once a day. The graph fills in over the coming days.").foregroundStyle(.secondary)
            } else {
                Chart(model.freeSpaceSamples) { s in
                    LineMark(x: .value("Day", s.day, unit: .day), y: .value("Free GB", ByteFormat.gigabytes(s.available)))
                        .foregroundStyle(Tokens.Palette.accent)
                    AreaMark(x: .value("Day", s.day, unit: .day), y: .value("Free GB", ByteFormat.gigabytes(s.available)))
                        .foregroundStyle(Tokens.Palette.accent.opacity(0.15))
                }
                .chartYAxisLabel("GB free")
                .frame(height: 140)
                if let first = model.freeSpaceSamples.first, let last = model.freeSpaceSamples.last, first.day != last.day {
                    let delta = last.available - first.available
                    Text(delta >= 0 ? "Up \(ByteFormat.string(delta)) since \(first.day.formatted(date: .abbreviated, time: .omitted))."
                         : "Down \(ByteFormat.string(-delta)) since \(first.day.formatted(date: .abbreviated, time: .omitted)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }

    private func growthCard(_ monitor: MonitorModel) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                Text("What grew").font(Tokens.Font.title)
                Spacer()
                if monitor.measuring {
                    ProgressView().controlSize(.small)
                    Text("Measuring \(monitor.progress.0)/\(monitor.progress.1)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Measure Now") { monitor.measure(model: model) }
                }
            }
            Text("Tidy measures your home and Library folders about once a day and compares them with the first measurement. A full measurement can take a minute or two.")
                .font(.caption).foregroundStyle(.secondary)
            if let c = monitor.change {
                Text("Since \(c.from.formatted(date: .abbreviated, time: .omitted)):").foregroundStyle(.secondary)
                if c.items.isEmpty { Text("Nothing changed by more than 100 MB.") }
                ForEach(c.items.prefix(15)) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(URL(fileURLWithPath: item.path).lastPathComponent).lineLimit(1)
                            Text(item.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text((item.delta >= 0 ? "+" : "−") + ByteFormat.string(abs(item.delta)))
                            .monospacedDigit().foregroundStyle(item.delta >= 0 ? Tokens.Palette.review : Tokens.Palette.accent)
                        Button("Show") { model.diskMap.go(toFolder: URL(fileURLWithPath: item.path)); model.selection = .diskMap }
                            .buttonStyle(.borderless)
                    }
                }
            } else {
                Text(monitor.snapshots.isEmpty ? "No measurement yet. Press Measure Now; the comparison appears after the second day."
                     : "One measurement so far. The comparison appears after the next one.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tidyCard()
    }
}
