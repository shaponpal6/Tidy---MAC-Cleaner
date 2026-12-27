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
                safetyCard
                historyCard
            }
            .padding(Tokens.Space.m)
        }
        .task {
            await model.refreshDisk()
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
        return f > 0.8 ? "A scan shows which caches you can safely remove.".tr : "Run a scan any time to keep it that way.".tr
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
                    Button {
                        model.selection = .smartScan
                        if !model.isScanning { model.startScan() }
                    } label: { Label("Scan Caches", systemImage: "sparkle.magnifyingglass") }
                        .buttonStyle(.tidy(large: true))
                        .disabled(model.isScanning)
                    Button { model.selection = .performance } label: { Label("Speed up my Mac".tr, systemImage: "speedometer") }
                        .buttonStyle(.tidy(.secondary, large: true))
                }
                .padding(.top, Tokens.Space.xs)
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

    private var ringTint: Color {
        ringFraction > 0.9 ? Tokens.Palette.danger : (ringFraction > 0.8 ? Tokens.Palette.review : Tokens.Palette.accent)
    }

    /// What Tidy looks at, and what it never touches.
    private var safetyCard: some View {
        HStack(alignment: .top, spacing: Tokens.Space.l) {
            promise("sparkles", .blue, "Only caches".tr, "Temporary copies your apps and tools make again by themselves.".tr)
            promise("lock.shield.fill", .green, "Your files stay".tr, "Documents, projects, downloads and app settings are never looked at.".tr)
        }
        .tidyCard()
    }

    private func promise(_ symbol: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            IconTile(symbol: symbol, color: color, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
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
            Button("Set Up") { model.showOnboarding = true }.buttonStyle(.tidy)
        }
        .tidyCard()
    }
}
