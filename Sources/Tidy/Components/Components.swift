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

/// Green / amber / red always paired with an icon and a word.
struct TierBadge: View {
    let tier: Tier
    var body: some View {
        Label(tier.displayName, systemImage: tier.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tier.color)
            .padding(.horizontal, Tokens.Space.xs)
            .padding(.vertical, 2)
            .background(tier.color.opacity(0.12), in: Capsule())
            .accessibilityLabel("\(tier.displayName) tier")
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
            Label(explanation.what, systemImage: "info.circle")
            Label(explanation.ifDeleted, systemImage: "trash")
            Label(explanation.recreation.displayText, systemImage: "arrow.triangle.2.circlepath")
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

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        }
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
            Text("\(count) item\(count == 1 ? "" : "s")").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            actions()
        }
        .padding(.horizontal, Tokens.Space.s)
        .padding(.vertical, Tokens.Space.xs + 2)
        .glassEffect(.regular, in: .rect(cornerRadius: Tokens.radius))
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
