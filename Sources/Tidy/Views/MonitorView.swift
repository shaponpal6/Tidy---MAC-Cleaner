import Charts
import SwiftUI
import TidyCore

/// Tracking: the free-space trend and alerts.
/// Everything here only measures; nothing is changed or deleted.
struct MonitorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var b = model
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.m) {
                trendCard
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

}
