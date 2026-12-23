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
                hero
                quickActions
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

    private var headline: String {
        let f = model.disk?.usedFraction ?? 0
        if f > 0.9 { return "Your Mac is almost full".tr }
        if f > 0.8 { return "Your Mac is getting full".tr }
        return "Your Mac has plenty of room".tr
    }

    private var subline: String {
        let f = model.disk?.usedFraction ?? 0
        if let report = model.report, report.safelyFreeable > 0 {
            return String(localized: "Tidy found \(ByteFormat.string(report.safelyFreeable)) you can safely remove.")
        }
        return f > 0.8 ? "A quick scan shows what you can safely remove.".tr : "Run a scan any time to keep it that way.".tr
    }

    private var hero: some View {
        HStack(spacing: Tokens.Space.l) {
            ZStack {
                DiskRing(fraction: ringFraction, lineWidth: 16, tint: ringTint)
                VStack(spacing: 0) {
                    Text("\(Int((ringFraction * 100).rounded()))%")
                        .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(value: ringFraction))
                    Text("full").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(width: 160, height: 160)
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(headline).font(.system(size: 28, weight: .bold, design: .rounded))
                Text(subline).font(.title3).foregroundStyle(.secondary)
                if let disk = model.disk {
                    HStack(spacing: 6) {
                        Text(ByteFormat.string(disk.available)).font(.title3.weight(.semibold)).monospacedDigit()
                        Text("free of \(ByteFormat.string(disk.total))").foregroundStyle(.secondary).monospacedDigit()
                    }
                    if disk.available < model.settings.lowSpaceThresholdBytes {
                        Label("Running low on space", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Tokens.Palette.review).font(.callout.weight(.medium))
                    }
                }
                HStack(spacing: Tokens.Space.s) {
                    scanButton(.regular, title: "Quick Scan".tr, symbol: "bolt.fill", tint: .blue)
                    scanButton(.advanced, title: "Deep Scan".tr, symbol: "sparkle.magnifyingglass", tint: .purple)
                }
                .padding(.top, Tokens.Space.xxs)
                Text("Quick: temporary files and logs. Deep: everything Tidy can find, you pick.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Tokens.Space.l)
        .background(
            LinearGradient(colors: [ringTint.opacity(0.16), ringTint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(ringTint.opacity(0.18), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func scanButton(_ mode: ScanMode, title: String, symbol: String, tint: Color) -> some View {
        Button {
            model.selection = .smartScan
            if !model.isScanning { model.startScan(mode) }
        } label: {
            Label(title.tr, systemImage: symbol).font(.headline).padding(.horizontal, Tokens.Space.xs)
        }
        .buttonStyle(.borderedProminent).tint(tint).controlSize(.extraLarge)
        .disabled(model.isScanning)
    }

    private var ringTint: Color {
        ringFraction > 0.9 ? Tokens.Palette.danger : (ringFraction > 0.8 ? Tokens.Palette.review : Tokens.Palette.accent)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text("What would you like to do?").font(.title3.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: Tokens.Space.s)], spacing: Tokens.Space.s) {
                tile(.smartScan, "Clean junk files".tr, "Temporary files, old logs and leftovers".tr)
                tile(.largeFiles, "Find big files".tr, "See what is taking the most room".tr)
                tile(.apps, "Remove apps".tr, "Uninstall apps completely, with their leftovers".tr)
                tile(.duplicates, "Find duplicates".tr, "Copies of the same file".tr)
                tile(.downloads, "Tidy Downloads".tr, "Old installers and files you forgot".tr)
                tile(.performance, "Speed up my Mac".tr, "See what slows it down".tr)
            }
        }
    }

    private func tile(_ section: SidebarSection, _ title: String, _ subtitle: String) -> some View {
        QuickTile(title: title, subtitle: subtitle, symbol: section.symbol, color: section.color) {
            model.selection = section
        }
    }

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                Text("What is using your space").font(.headline)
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: Tokens.Space.s, alignment: .leading)],
                      alignment: .leading, spacing: Tokens.Space.s) {
                ForEach(model.usage) { slice in
                    HStack(spacing: Tokens.Space.s) {
                        IconTile(symbol: slice.symbol, color: slice.color, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(slice.name.tr).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text(ByteFormat.string(slice.bytes)).font(.headline).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Tokens.Space.xs)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(slice.color.opacity(0.08)))
                    .help(slice.id == "system" ? "macOS itself, temporary memory files, other users and anything Tidy is not allowed to read." : slice.name)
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
