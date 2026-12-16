import AppKit
import SwiftUI
import TidyCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Safety") {
                Toggle(isOn: $model.settings.dryRun) {
                    VStack(alignment: .leading) {
                        Text("Dry run")
                        Text("Check and record what would be removed, but delete nothing. Keep this on for your first few runs.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Full Disk Access") {
                    if model.hasFullDiskAccess {
                        Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(Tokens.Palette.safe)
                    } else {
                        Button("Set Up…") { model.showOnboarding = true }
                    }
                }
            }

            Section("Categories in Smart Scan") {
                ForEach(CategoryID.allCases, id: \.self) { category in
                    Toggle(isOn: Binding(get: { model.settings.enabledCategories.contains(category) },
                                         set: { on in
                                             if on { model.settings.enabledCategories.insert(category) }
                                             else { model.settings.enabledCategories.remove(category) }
                                         })) {
                        Label(category.displayName, systemImage: category.symbol)
                    }
                }
            }

            Section("Automatic clean") {
                Toggle("Clean Safe items automatically", isOn: $model.settings.autoCleanEnabled)
                Stepper("Every \(model.settings.autoCleanIntervalDays) days",
                        value: $model.settings.autoCleanIntervalDays, in: 1...30)
                    .disabled(!model.settings.autoCleanEnabled)
                Stepper("Also when free space is below \(Int(model.settings.lowSpaceThresholdGB)) GB",
                        value: $model.settings.lowSpaceThresholdGB, in: 5...200, step: 5)
                    .disabled(!model.settings.autoCleanEnabled)
                Text("The automatic clean only removes Safe items. Review items always wait for you.")
                    .font(.caption).foregroundStyle(.secondary)
                if let last = model.settings.lastAutoClean {
                    LabeledContent("Last run", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Toggle("Open Tidy at login", isOn: Binding(get: { model.apps.launchAtLogin },
                                                          set: { model.apps.setLaunchAtLogin($0) }))
            }

            Section("Notifications and sound") {
                Toggle("Notify me after a clean and when space is low", isOn: $model.settings.notificationsEnabled)
                Toggle("Play a sound when a clean finishes", isOn: $model.settings.soundEnabled)
            }

            Section("Guide") {
                Picker("Guide language", selection: $model.settings.guideLanguage) {
                    ForEach(GuideLanguage.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section("Large Files and Duplicates") {
                Stepper("Smallest duplicate: \(model.settings.duplicateMinimumMB) MB",
                        value: $model.settings.duplicateMinimumMB, in: 1...1000)
            }

            Section {
                ForEach(model.settings.exclusions, id: \.self) { path in
                    HStack {
                        Text(path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) {
                            model.settings.exclusions.removeAll { $0 == path }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(path)")
                    }
                }
                Button("Add Folder or File…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        for url in panel.urls where !model.settings.exclusions.contains(url.path) {
                            model.settings.exclusions.append(url.path)
                        }
                    }
                }
            } header: {
                Text("Never touch")
            } footer: {
                Text("Tidy skips these in every scan and every clean.").font(.caption)
            }

            if !model.settings.customCacheFolders.isEmpty {
                Section("Cache folders you chose") {
                    ForEach(model.settings.customCacheFolders.sorted(by: { $0.key < $1.key }), id: \.key) { ruleID, path in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(RuleCatalog.rule(id: ruleID)?.title ?? ruleID)
                                Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Button("Forget") { model.settings.customCacheFolders[ruleID] = nil }
                        }
                    }
                }
            }

            Section("Files") {
                Button("Show History Log") { Finder.reveal(model.env.historyFile) }
                Button("Show Settings Folder") { Finder.reveal(model.env.supportDirectory) }
            }
        }
        .formStyle(.grouped)
    }
}
