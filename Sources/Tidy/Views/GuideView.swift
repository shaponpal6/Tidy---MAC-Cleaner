import AppKit
import SwiftUI
import TidyCore

/// Things Tidy deliberately does not delete itself, with steps the user can
/// follow. Commands are shown for copying only. Tidy never runs them.
struct GuideView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []

    var body: some View {
        @Bindable var model = model
        let lang = model.settings.guideLanguage
        let guide = model.guide
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                HStack {
                    Text(lang == .bengali ? "এগুলো Tidy নিজে মোছে না। ধাপগুলো দেখে আপনি নিজে করতে পারেন।".tr
                                          : "Tidy doesn't remove these by itself. Follow the steps if you want to.".tr)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Language", selection: $model.settings.guideLanguage) {
                        ForEach(GuideLanguage.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if guide.loading && guide.findings.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                ForEach(sorted(guide.findings)) { finding in
                    card(finding, lang: lang)
                }
            }
            .padding(Tokens.Space.m)
        }
        .task { if guide.findings.isEmpty { guide.load() } }
        .toolbar { ToolbarItem { Button("Measure Again", systemImage: "arrow.clockwise") { guide.load() } } }
    }

    private func sorted(_ findings: [GuideFinding]) -> [GuideFinding] {
        findings.sorted { ($0.present ? 1 : 0, $0.bytes ?? 0) > ($1.present ? 1 : 0, $1.bytes ?? 0) }
    }

    private func card(_ finding: GuideFinding, lang: GuideLanguage) -> some View {
        let entry = finding.entry
        let isOpen = expanded.contains(entry.id)
        return VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Button {
                if isOpen { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
            } label: {
                HStack {
                    Image(systemName: entry.symbol).frame(width: 28).foregroundStyle(Tokens.Palette.accent)
                    Text(entry.title.text(lang)).font(.headline)
                    Spacer()
                    if let bytes = finding.bytes, finding.present {
                        Text(ByteFormat.string(bytes)).monospacedDigit()
                    } else if !finding.present {
                        Text(lang == .bengali ? "পাওয়া যায়নি" : "Not found").foregroundStyle(.secondary)
                    }
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                Text(entry.why.text(lang)).foregroundStyle(.secondary)
                ForEach(Array(entry.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(step.text(lang))
                    }
                }
                ForEach(entry.commands, id: \.self) { command in
                    HStack {
                        Text(command).font(.callout.monospaced()).textSelection(.enabled)
                        Spacer()
                        Button("Copy") { Finder.copy(command) }.controlSize(.small)
                    }
                    .padding(Tokens.Space.xs)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: Tokens.smallRadius))
                }
                if let url = entry.settingsURL {
                    Button(lang == .bengali ? "সেটিংস খুলুন" : "Open Settings") { NSWorkspace.shared.open(url) }
                }
            }
        }
        .tidyCard()
    }
}
