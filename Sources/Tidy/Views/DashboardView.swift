import AppKit
import Charts
import SwiftUI
import TidyCore

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ringFraction: Double = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.m) {
                DryRunBanner()
                if !model.hasFullDiskAccess { accessCard }
                HStack(alignment: .top, spacing: Tokens.Space.m) {
                    diskCard
                    freeableCard
                }
                usageCard
                historyCard
            }
            .padding(Tokens.Space.m)
        }
        .task {
            await model.refreshDisk()
            if model.usage.isEmpty { await model.loadUsage() }
            withAnimation(Tokens.Motion.fill(reduceMotion)) { ringFraction = model.disk?.usedFraction ?? 0 }
        }
    }

    private var diskCard: some View {
        HStack(spacing: Tokens.Space.m) {
            ZStack {
                DiskRing(fraction: ringFraction, tint: ringTint)
                VStack(spacing: 0) {
                    Text("\(Int((ringFraction * 100).rounded()))%")
                        .font(Tokens.Font.number)
                        .contentTransition(.numericText(value: ringFraction))
                    Text("used").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text("Free space").font(.headline)
                CountUpBytes(target: model.disk?.available ?? 0)
                if let disk = model.disk {
                    Text("of \(ByteFormat.string(disk.total))").foregroundStyle(.secondary).monospacedDigit()
                    if disk.available < model.settings.lowSpaceThresholdBytes {
                        Label("Low on space", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Tokens.Palette.review)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .tidyCard()
        .accessibilityElement(children: .combine)
    }

    private var ringTint: Color {
        ringFraction > 0.9 ? Tokens.Palette.danger : (ringFraction > 0.8 ? Tokens.Palette.review : Tokens.Palette.accent)
    }

    private var freeableCard: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("Safe to clean").font(.headline)
            if let report = model.report {
                CountUpBytes(target: report.safelyFreeable, font: Tokens.Font.number)
                Text("from the last scan, \(report.finishedAt.relative)").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Run a scan to see what can go.").foregroundStyle(.secondary)
            }
            Spacer(minLength: Tokens.Space.xs)
            Button {
                model.selection = .smartScan
                if !model.isScanning { model.startScan() }
            } label: {
                Label("Smart Scan", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isScanning)
        }
        .frame(width: 240)
        .tidyCard()
    }

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                Text("What's using space").font(.headline)
                Spacer()
                if model.usageLoading { ProgressView().controlSize(.small) }
                Button("Refresh") { model.usage = []; Task { await model.loadUsage() } }.disabled(model.usageLoading)
            }
            if model.usage.isEmpty && !model.usageLoading {
                Text("Measuring…").foregroundStyle(.secondary)
            }
            let total = max(1, model.usage.reduce(Int64(0)) { $0 + $1.bytes })
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(model.usage) { slice in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(slice.color)
                            .frame(width: max(2, geo.size.width * CGFloat(slice.bytes) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], spacing: Tokens.Space.xs) {
                ForEach(model.usage) { slice in
                    HStack(spacing: Tokens.Space.xs) {
                        Circle().fill(slice.color).frame(width: 8, height: 8)
                        Label(slice.name, systemImage: slice.symbol)
                        Spacer()
                        Text(ByteFormat.string(slice.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .tidyCard()
        .animation(Tokens.Motion.ease(reduceMotion), value: model.usage)
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            Text("Free space, last 30 days").font(.headline)
            if model.freeSpaceSamples.count < 2 {
                Text("Tidy records free space once a day. The graph fills in over the coming days.")
                    .foregroundStyle(.secondary)
            } else {
                Chart(model.freeSpaceSamples) { sample in
                    AreaMark(x: .value("Day", sample.day, unit: .day),
                             y: .value("Free GB", ByteFormat.gigabytes(sample.available)))
                        .foregroundStyle(Tokens.Palette.accent.opacity(0.15))
                    LineMark(x: .value("Day", sample.day, unit: .day),
                             y: .value("Free GB", ByteFormat.gigabytes(sample.available)))
                        .foregroundStyle(Tokens.Palette.accent)
                    RuleMark(y: .value("Low space", model.settings.lowSpaceThresholdGB))
                        .foregroundStyle(Tokens.Palette.review)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                .chartYAxisLabel("GB free")
                .frame(height: 160)
            }
        }
        .tidyCard()
    }

    private var accessCard: some View {
        HStack {
            Label("Full Disk Access is off, so some folders can't be measured.", systemImage: "lock")
            Spacer()
            Button("Set Up") { model.showOnboarding = true }
        }
        .tidyCard()
    }
}
