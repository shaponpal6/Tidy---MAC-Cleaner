import AppKit
import SwiftUI
import TidyCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: $model.settings.dryRun) {
                    VStack(alignment: .leading) {
                        Text("Practice mode (dry run)")
                        Text("Tidy checks and records what it would remove, but deletes nothing. Good for trying Tidy out.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $model.settings.alwaysUseTrash) {
                    VStack(alignment: .leading) {
                        Text("Always move to the Trash")
                        Text("Safe caches go to the Trash too, instead of being deleted for good, so you can put anything back. Space comes back when you empty the Trash.")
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
            } header: {
                Text("Safety")
            } footer: {
                Text("Tidy never removes anything on its own. Every clean waits for you to pick items and press Clean.")
                    .font(.caption)
            }

            Section("Categories to scan") {
                ForEach(CategoryID.allCases, id: \.self) { category in
                    Toggle(isOn: Binding(get: { model.settings.enabledCategories.contains(category) },
                                         set: { on in
                                             if on { model.settings.enabledCategories.insert(category) }
                                             else { model.settings.enabledCategories.remove(category) }
                                         })) {
                        VStack(alignment: .leading) {
                            Label(category.displayName, systemImage: category.symbol)
                            Text(category.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Cleanup depth") {
                Picker("A project counts as idle after", selection: Binding(get: { model.settings.projectIdleDays },
                                                                           set: { model.settings.projectIdleDays = $0 })) {
                    Text("Any time (list every project)").tag(0)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                Picker("App Data lists folders over", selection: Binding(get: { model.settings.appDataMinimumMB },
                                                                         set: { model.settings.appDataMinimumMB = $0 })) {
                    Text("50 MB").tag(50)
                    Text("100 MB").tag(100)
                    Text("500 MB").tag(500)
                    Text("1 GB").tag(1000)
                }
            }

            Section {
                ForEach(model.settings.projectFolders, id: \.self) { path in
                    HStack {
                        Text(path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) {
                            model.settings.projectFolders.removeAll { $0 == path }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(path)")
                    }
                }
                Button("Add Project Folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        for url in panel.urls where !model.settings.projectFolders.contains(url.path) {
                            model.settings.projectFolders.append(url.path)
                        }
                    }
                }
            } header: {
                Text("Where your code projects are")
            } footer: {
                Text("Tidy already looks in common places like Developer, Projects, Sites and Documents. Add a folder here if your projects live somewhere else. Tidy only lists build folders (like node_modules or vendor) of projects you have not touched for 30 days.")
                    .font(.caption)
            }

            Section {
                Toggle("Remind me to clean", isOn: $model.settings.remindersEnabled)
                Stepper("Every \(model.settings.reminderIntervalDays) days",
                        value: $model.settings.reminderIntervalDays, in: 1...60)
                    .disabled(!model.settings.remindersEnabled)
                Stepper("Also when free space is below \(Int(model.settings.lowSpaceThresholdGB)) GB",
                        value: $model.settings.lowSpaceThresholdGB, in: 5...200, step: 5)
                    .disabled(!model.settings.remindersEnabled)
                if let last = model.settings.lastReminder {
                    LabeledContent("Last reminder", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Toggle("Open Tidy at login", isOn: Binding(get: { model.apps.launchAtLogin },
                                                          set: { model.apps.setLaunchAtLogin($0) }))
            } header: {
                Text("Reminders")
            } footer: {
                Text("A reminder is only a notification. Tidy never scans or cleans by itself; you open Tidy and decide.")
                    .font(.caption)
            }

            Section("Notifications and sound") {
                Toggle("Show notifications (reminders, low space, clean finished)", isOn: $model.settings.notificationsEnabled)
                Toggle("Play a sound when a clean finishes", isOn: $model.settings.soundEnabled)
            }

            Section("Language") {
                Picker("Language", selection: $model.settings.guideLanguage) {
                    ForEach(GuideLanguage.allCases) { Text($0.displayName).tag($0) }
                }
                .onChange(of: model.settings.guideLanguage) { _, language in AppLanguage.apply(language) }
                if model.settings.guideLanguage.rawValue != AppLanguage.current {
                    Button("Restart Tidy to change the language") { AppLanguage.restart() }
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

            Section {
                @Bindable var lic = model.license
                Text(lic.summary)
                if case .licensed = lic.state {
                    Button("Remove License from This Mac") { lic.deactivate() }
                } else {
                    TextField("Paste license key", text: $lic.entry)
                    Button("Activate") { lic.activate() }.disabled(lic.entry.isEmpty)
                }
                if let m = lic.message { Text(m).font(.caption).foregroundStyle(.secondary) }
            } header: {
                Text("License")
            } footer: {
                Text("Activation works offline and sends nothing anywhere.").font(.caption)
            }

            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                Text("Tidy lists what can go and removes only what you pick. It does not connect to the internet.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Files") {
                Button("Show History Log") { Finder.reveal(model.env.historyFile) }
                Button("Show Settings Folder") { Finder.reveal(model.env.supportDirectory) }
                Button("Save Problem Report…") { ProblemReport.save(env: model.env) }
                Text("The report holds file names from your clean history. Read it before you send it to anyone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
