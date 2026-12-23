import AppKit
import SwiftUI
import TidyCore

/// The disk ring: fills on appear, follows real progress while cleaning.
struct DiskRing: View {
    var fraction: Double
    var lineWidth: CGFloat = 18
    var tint: Color = Tokens.Palette.accent
    var spinning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotation = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(Tokens.Palette.ringTrack, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: spinning ? 0.28 : max(0.001, min(1, fraction)))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90 + rotation))
        }
        .onChange(of: spinning, initial: true) { _, isSpinning in
            if isSpinning && !reduceMotion {
                rotation = 0
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { rotation = 360 }
            } else {
                withAnimation(.easeOut(duration: Tokens.Motion.quick)) { rotation = 0 }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(spinning ? "Scanning" : "\(Int(fraction * 100)) percent")
    }
}

/// A byte count that rolls to its new value.
struct RollingBytes: View {
    var bytes: Int64
    var font: Font = Tokens.Font.number

    var body: some View {
        Text(ByteFormat.string(bytes))
            .font(font)
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(bytes)))
            .accessibilityLabel(ByteFormat.string(bytes))
    }
}

/// Counts up from zero when it appears (free space, freed space).
struct CountUpBytes: View {
    var target: Int64
    var font: Font = Tokens.Font.hero
    @State private var shown: Int64 = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RollingBytes(bytes: shown, font: font)
            .onChange(of: target, initial: true) { _, newValue in
                withAnimation(Tokens.Motion.fill(reduceMotion)) { shown = newValue }
            }
    }
}

/// A rounded colour tile with a white symbol: the app's icon language.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [color.opacity(0.95), color.mix(with: .black, by: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
            .shadow(color: color.opacity(0.28), radius: 4, y: 2)
            .accessibilityHidden(true)
    }
}

extension CategoryID {
    var color: Color {
        switch self {
        case .general: Color(red: 0.40, green: 0.47, blue: 0.60)
        case .appCaches: Color(red: 0.38, green: 0.36, blue: 0.90)
        case .browsersChat: Color(red: 0.10, green: 0.62, blue: 0.78)
        case .xcodeIOS: Color(red: 0.16, green: 0.50, blue: 0.96)
        case .iosDevices: Color(red: 0.92, green: 0.30, blue: 0.52)
        case .androidJS: Color(red: 0.20, green: 0.68, blue: 0.36)
        case .devTools: Color(red: 0.96, green: 0.55, blue: 0.12)
        case .projects: Color(red: 0.60, green: 0.38, blue: 0.84)
        case .videoEditing: Color(red: 0.88, green: 0.24, blue: 0.22)
        case .photoAudio: Color(red: 0.12, green: 0.72, blue: 0.62)
        case .mail: Color(red: 0.26, green: 0.60, blue: 0.95)
        case .leftovers: Color(red: 0.55, green: 0.52, blue: 0.50)
        }
    }
}

extension SidebarSection {
    var color: Color {
        switch self {
        case .dashboard: Color(red: 0.16, green: 0.50, blue: 0.96)
        case .smartScan: Color(red: 0.38, green: 0.36, blue: 0.90)
        case .performance: Color(red: 0.96, green: 0.55, blue: 0.12)
        case .monitor: Color(red: 0.12, green: 0.72, blue: 0.62)
        case .largeFiles: Color(red: 0.88, green: 0.24, blue: 0.22)
        case .diskMap: Color(red: 0.10, green: 0.62, blue: 0.78)
        case .appData: Color(red: 0.60, green: 0.38, blue: 0.84)
        case .downloads: Color(red: 0.26, green: 0.60, blue: 0.95)
        case .devTools: Color(red: 0.55, green: 0.52, blue: 0.50)
        case .admin: Color(red: 0.40, green: 0.47, blue: 0.60)
        case .storageAudit: Color(red: 0.20, green: 0.68, blue: 0.36)
        case .duplicates: Color(red: 0.92, green: 0.30, blue: 0.52)
        case .apps: Color(red: 0.96, green: 0.45, blue: 0.20)
        case .guide: Color(red: 0.10, green: 0.62, blue: 0.78)
        case .history: Color(red: 0.55, green: 0.52, blue: 0.50)
        case .settings: Color(red: 0.40, green: 0.47, blue: 0.60)
        }
    }
}

/// The size shown on the right of a row.
struct SizePill: View {
    let bytes: Int64
    var body: some View {
        Text(ByteFormat.string(bytes))
            .font(.callout.weight(.semibold)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// A big friendly button-tile for the home screen.
struct QuickTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Space.s) {
                IconTile(symbol: symbol, color: color, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.headline)
                    Text(subtitle.tr).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(Tokens.Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.Palette.cardBackground, in: RoundedRectangle(cornerRadius: Tokens.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.radius, style: .continuous)
                .strokeBorder(hovering ? color.opacity(0.55) : Tokens.Palette.separator.opacity(0.5), lineWidth: hovering ? 1.5 : 0.5))
            .shadow(color: hovering ? color.opacity(0.18) : Tokens.Shadow.color, radius: hovering ? 10 : Tokens.Shadow.radius, y: 2)
            .scaleEffect(hovering ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Green / amber / red always paired with an icon and a word.
struct TierBadge: View {
    let tier: Tier
    var body: some View {
        Label(tier.plainName, systemImage: tier.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tier.color)
            .padding(.horizontal, Tokens.Space.xs)
            .padding(.vertical, 2)
            .background(tier.color.opacity(0.12), in: Capsule())
            .accessibilityLabel(tier.plainName)
    }
}

/// A checkmark that draws itself.
struct DrawnCheckmark: View {
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(Tokens.Palette.safe.opacity(0.14))
            CheckShape()
                .trim(from: 0, to: progress)
                .stroke(Tokens.Palette.safe, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                .padding(28)
        }
        .onAppear {
            if reduceMotion { progress = 1 } else {
                withAnimation(.easeOut(duration: Tokens.Motion.slow).delay(0.05)) { progress = 1 }
            }
        }
        .accessibilityLabel("Done")
    }
}

struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.12))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
        return p
    }
}

/// "What it is, what happens if deleted, recreated or not."
struct ExplanationView: View {
    let explanation: Explanation
    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Label(explanation.what.tr, systemImage: "info.circle")
            Label("If you remove it:".tr + " " + explanation.ifDeleted.tr, systemImage: "trash")
            Label(explanation.recreation.displayText.tr, systemImage: "arrow.triangle.2.circlepath")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Moved-to-Trash and actually-freed, always shown separately.
struct FreedSummary: View {
    let freed: Int64
    let trashed: Int64
    var dryRun = false

    var body: some View {
        HStack(spacing: Tokens.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dryRun ? "Would free now" : "Actually freed").font(.caption).foregroundStyle(.secondary)
                RollingBytes(bytes: freed)
            }
            Divider().frame(height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(dryRun ? "Would move to Trash" : "Moved to Trash").font(.caption).foregroundStyle(.secondary)
                RollingBytes(bytes: trashed)
            }
            if trashed > 0 && !dryRun {
                Text("Frees space only after the Trash is emptied.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// This month's and all-time totals. Freed space and Trash stay separate.
struct TotalsCard: View {
    let entries: [HistoryEntry]

    var body: some View {
        let month = CleanTotals.thisMonth(entries)
        let all = CleanTotals(entries)
        if all.cleans > 0 {
            Grid(alignment: .leading, horizontalSpacing: Tokens.Space.l, verticalSpacing: Tokens.Space.xs) {
                GridRow {
                    Text(verbatim: "")
                    Text("Freed")
                    Text("Moved to Trash")
                    Text("Cleans")
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize()
                row("This month", month)
                row("All time", all)
            }
            .tidyCard()
        }
    }

    private func row(_ title: String, _ totals: CleanTotals) -> some View {
        GridRow {
            Text(title.tr).font(.headline)
            Text(ByteFormat.string(totals.freed)).monospacedDigit()
            Text(ByteFormat.string(totals.trashed)).monospacedDigit()
            Text(verbatim: "\(totals.cleans)").monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// A centred, friendly screen for "nothing here yet": big icon, plain words
/// and one clear button. The button lives inside, so it is never pushed away.
struct EmptyStateView: View {
    let symbol: String
    let title: String
    var color: Color = Tokens.Palette.accent
    let message: String
    var actionTitle: String?
    var actionSymbol: String = "magnifyingglass"
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            IconTile(symbol: symbol, color: color, size: 84)
            VStack(spacing: Tokens.Space.xs) {
                Text(title.tr).font(.system(size: 26, weight: .bold, design: .rounded))
                Text(message.tr).font(.title3).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 480)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(action: action) {
                    Label(actionTitle.tr, systemImage: actionSymbol).font(.headline).padding(.horizontal, Tokens.Space.xs)
                }
                .buttonStyle(.borderedProminent).tint(color).controlSize(.extraLarge)
                .padding(.top, Tokens.Space.xs)
            }
        }
        .padding(Tokens.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A glass bottom bar that shows the selection size and the main action.
struct SelectionBar<Actions: View>: View {
    let selectedBytes: Int64
    let count: Int
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Selected").font(.caption).foregroundStyle(.secondary)
                RollingBytes(bytes: selectedBytes)
            }
            Text("\(count) item\(plural(count))").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            actions()
        }
        .padding(.horizontal, Tokens.Space.s)
        .padding(.vertical, Tokens.Space.xs + 2)
        .glassBar()
        .padding(Tokens.Space.s)
    }
}

struct DryRunBanner: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingOff = false
    var body: some View {
        if model.settings.dryRun {
            HStack {
                Label("Practice mode is on: Tidy shows what it would remove, but deletes nothing.",
                      systemImage: "testtube.2")
                    .font(.callout)
                Spacer()
                Button("Turn Off…") { confirmingOff = true }
                    .controlSize(.small)
            }
            .padding(.horizontal, Tokens.Space.s)
            .padding(.vertical, Tokens.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.Palette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: Tokens.smallRadius))
            .confirmationDialog("Turn off practice mode?", isPresented: $confirmingOff) {
                Button("Turn Off") { model.settings.dryRun = false }
                Button("Keep It On", role: .cancel) {}
            } message: {
                Text("Cleaning will then really remove the items you pick. Tidy still asks before every clean.")
            }
        }
    }
}

enum Finder {
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension Date {
    var relative: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: Date())
    }
}

extension Color {
    func mix(with other: Color, by amount: Double) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .black
        let t = CGFloat(amount)
        return Color(red: a.redComponent * (1 - t) + b.redComponent * t,
                     green: a.greenComponent * (1 - t) + b.greenComponent * t,
                     blue: a.blueComponent * (1 - t) + b.blueComponent * t)
    }
}

private extension View {
    /// Liquid Glass on macOS 26; a frosted material on older versions.
    @ViewBuilder func glassBar() -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: Tokens.radius))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: Tokens.radius))
        }
    }
}

/// The tick box at the left of a list row.
struct RowCheck<ID: Hashable>: View {
    let id: ID
    @Binding var selection: Set<ID>
    let label: String
    var body: some View {
        Toggle("", isOn: Binding(get: { selection.contains(id) },
                                 set: { on in if on { selection.insert(id) } else { selection.remove(id) } }))
            .toggleStyle(.checkbox).labelsHidden()
            .accessibilityLabel("Select \(label)")
    }
}

/// "Select all" above a list. Ticks what is shown, so filters narrow it.
struct SelectAllBar<ID: Hashable>: View {
    let ids: [ID]
    @Binding var selection: Set<ID>
    var body: some View {
        let chosen = ids.filter { selection.contains($0) }.count
        HStack(spacing: Tokens.Space.s) {
            Button("Select All (\(ids.count))", systemImage: "checkmark.square") { selection.formUnion(ids) }
                .disabled(ids.isEmpty || chosen == ids.count)
            Button("Clear", systemImage: "square") { selection.removeAll() }
                .disabled(selection.isEmpty)
            Text(selection.isEmpty ? "Tick the boxes on the left" : "\(selection.count) selected")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
        }
        .controlSize(.small)
        .padding(.horizontal, Tokens.Space.s).padding(.bottom, Tokens.Space.xs)
    }
}
