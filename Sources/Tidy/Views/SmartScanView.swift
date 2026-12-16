import AppKit
import SwiftUI
import TidyCore

struct SmartScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var cards
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            DryRunBanner().padding([.horizontal, .top], Tokens.Space.m)
            Group {
                switch model.phase {
                case .idle: idle
                case .scanning: scanning
                case .results: results
                case .cleaning: cleaning
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        }
        .animation(Tokens.Motion.ease(reduceMotion), value: model.phase)
        .toolbar {
            ToolbarItem {
                if model.isScanning {
                    Button("Cancel", systemImage: "xmark") { model.cancelScan() }
                } else {
                    Button("Scan Again", systemImage: "arrow.clockwise") { model.startScan() }
                        .disabled(model.phase == .cleaning)
                }
            }
        }
        .sheet(isPresented: $confirming) { ConfirmCleanSheet() }
    }

    // MARK: Idle

    private var idle: some View {
        VStack(spacing: Tokens.Space.m) {
            Image(systemName: "sparkles").font(.system(size: 56)).foregroundStyle(Tokens.Palette.accent)
            Text("Find what's safe to remove").font(Tokens.Font.title)
            Text("Tidy looks at caches, logs and developer leftovers. It never touches your documents or source code.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            Button("Start Smart Scan") { model.startScan() }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(Tokens.Space.l)
    }

    // MARK: Scanning

    private var scanning: some View {
        VStack(spacing: Tokens.Space.m) {
            ZStack {
                DiskRing(fraction: 0.28, lineWidth: 12, spinning: true)
                RollingBytes(bytes: model.liveItems.reduce(0) { $0 + $1.allocatedSize })
            }
            .frame(width: 160, height: 160)
            .padding(.top, Tokens.Space.l)
            Text(model.currentRule.isEmpty ? "Starting…" : model.currentRule).font(.headline)
            Text(model.currentPath)
                .font(.caption.monospaced()).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
                .contentTransition(.opacity)
            categoryGrid(interactive: false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.Space.m)
    }

    // MARK: Results

    private var results: some View {
        ZStack {
            if let open = model.openCategory {
                CategoryDetailView(category: open, namespace: cards)
                    .transition(.opacity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Tokens.Space.m) {
                        summaryHeader
                        folderRequests
                        categoryGrid(interactive: true)
                        unreadable
                    }
                    .padding(Tokens.Space.m)
                    .padding(.bottom, 80)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            SelectionBar(selectedBytes: model.selectedBytes, count: model.selectedItems.count) {
                Button(model.settings.dryRun ? "Dry Run Clean" : "Clean") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selectedItems.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    private var summaryHeader: some View {
        let report = model.report
        return HStack(spacing: Tokens.Space.m) {
            stat("Safe", report?.total(tier: .safe) ?? 0, .safe)
            stat("Review", report?.total(tier: .review) ?? 0, .review)
            Spacer()
            if let report {
                Text("Scanned in \(String(format: "%.1f", report.finishedAt.timeIntervalSince(report.startedAt))) s")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func stat(_ title: String, _ bytes: Int64, _ tier: Tier) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            TierBadge(tier: tier)
            CountUpBytes(target: bytes, font: Tokens.Font.number)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var folderRequests: some View {
        if let requests = model.report?.folderRequests, !requests.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                ForEach(requests) { request in
                    HStack {
                        Label("Tidy couldn't find the \(request.appName) cache folder.", systemImage: "folder.badge.questionmark")
                        Spacer()
                        Button("Choose Folder…") { model.chooseFolder(for: request) }
                    }
                    .help(request.hint)
                }
            }
            .tidyCard()
        }
    }

    @ViewBuilder private var unreadable: some View {
        if let places = model.report?.unreadableLocations, !places.isEmpty {
            DisclosureGroup("\(places.count) places couldn't be read") {
                VStack(alignment: .leading) {
                    ForEach(places, id: \.self) { Text($0).font(.caption.monospaced()) }
                    if !model.hasFullDiskAccess {
                        Button("Set Up Full Disk Access") { model.showOnboarding = true }
                    }
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private func categoryGrid(interactive: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: Tokens.Space.s)], spacing: Tokens.Space.s) {
            ForEach(model.categoriesBySize, id: \.self) { category in
                CategoryCard(category: category, interactive: interactive)
                    .matchedGeometryEffect(id: category, in: cards, isSource: model.openCategory == nil)
                    .transition(Tokens.Motion.appear(reduceMotion))
                    .onTapGesture {
                        guard interactive else { return }
                        withAnimation(Tokens.Motion.spring(reduceMotion)) { model.openCategory = category }
                    }
            }
        }
        .animation(Tokens.Motion.spring(reduceMotion), value: model.categoriesBySize)
    }

    // MARK: Cleaning

    private var cleaning: some View {
        VStack(spacing: Tokens.Space.m) {
            ZStack {
                DiskRing(fraction: model.cleanProgress, lineWidth: 12)
                Text("\(Int(model.cleanProgress * 100))%").font(Tokens.Font.number)
                    .contentTransition(.numericText(value: model.cleanProgress))
            }
            .frame(width: 160, height: 160)
            .animation(Tokens.Motion.ease(reduceMotion), value: model.cleanProgress)
            Text(model.settings.dryRun ? "Checking…" : "Cleaning…").font(.headline)
            Text(model.cleanCurrent).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    // MARK: Done

    private var done: some View {
        ScrollView {
            VStack(spacing: Tokens.Space.m) {
                DrawnCheckmark().frame(width: 96, height: 96).padding(.top, Tokens.Space.l)
                if let result = model.lastResult {
                    FreedSummary(freed: result.freedPermanently, trashed: result.movedToTrash, dryRun: result.dryRun)
                    if let change = result.entry.measuredFreeChange, !result.dryRun {
                        Text("Free space changed by \(ByteFormat.string(change)) while cleaning.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !result.skipped.isEmpty {
                        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                            Text("Skipped \(result.skipped.count)").font(.headline)
                            ForEach(result.skipped) { item in
                                VStack(alignment: .leading) {
                                    Text(item.title)
                                    Text(item.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: 520, alignment: .leading)
                        .tidyCard()
                    }
                }
                HStack {
                    Button("View History") { model.selection = .history }
                    Button("Done") { model.resetScan() }.buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(Tokens.Space.m)
        }
    }
}

// MARK: - Category card

private struct CategoryCard: View {
    @Environment(AppModel.self) private var model
    let category: CategoryID
    let interactive: Bool

    var body: some View {
        let items = model.items(in: category)
        let total = items.reduce(Int64(0)) { $0 + $1.allocatedSize }
        let selected = items.filter { model.selectedIDs.contains($0.id) }.reduce(Int64(0)) { $0 + $1.allocatedSize }
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: category.symbol)
                .font(.title2).foregroundStyle(Tokens.Palette.accent)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.displayName).font(.headline)
                Text("\(items.count) item\(items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                RollingBytes(bytes: total)
                if interactive {
                    Text("\(ByteFormat.string(selected)) selected").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if interactive { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
        }
        .tidyCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(interactive ? .isButton : [])
    }
}

// MARK: - Category detail

private struct CategoryDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let category: CategoryID
    let namespace: Namespace.ID
    @State private var expanded: UUID?

    var body: some View {
        let items = model.items(in: category)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(Tokens.Motion.spring(reduceMotion)) { model.openCategory = nil }
                } label: { Label("All categories", systemImage: "chevron.left") }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Menu("Select") {
                    Button("All Safe") { model.setAll(in: category, tier: .safe, selected: true) }
                    Button("All Review") { model.setAll(in: category, tier: .review, selected: true) }
                    Divider()
                    Button("None") {
                        model.setAll(in: category, tier: .safe, selected: false)
                        model.setAll(in: category, tier: .review, selected: false)
                    }
                }
                .fixedSize()
            }
            .padding(Tokens.Space.s)
            HStack {
                Image(systemName: category.symbol).font(.title2).foregroundStyle(Tokens.Palette.accent)
                Text(category.displayName).font(Tokens.Font.title)
                Spacer()
                RollingBytes(bytes: items.reduce(0) { $0 + $1.allocatedSize })
            }
            .padding(.horizontal, Tokens.Space.s)
            .matchedGeometryEffect(id: category, in: namespace, isSource: true)
            List {
                ForEach([Tier.safe, .review, .locked], id: \.self) { tier in
                    let rows = items.filter { $0.tier == tier }
                    if !rows.isEmpty {
                        Section {
                            ForEach(rows) { row($0) }
                        } header: {
                            HStack { TierBadge(tier: tier); Text(sectionNote(tier)).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func sectionNote(_ tier: Tier) -> String {
        switch tier {
        case .safe: "Deleted for good. Apps rebuild these."
        case .review: "Moved to the Trash, so you can put them back."
        default: "Tidy won't remove these."
        }
    }

    private func row(_ item: JunkItem) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            HStack(spacing: Tokens.Space.s) {
                Toggle("", isOn: Binding(get: { model.selectedIDs.contains(item.id) },
                                         set: { _ in model.toggle(item) }))
                    .labelsHidden()
                    .disabled(!item.isCleanable)
                    .accessibilityLabel("Select \(item.title)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if let reason = item.blockedReason {
                        Label(reason, systemImage: "pause.circle").font(.caption).foregroundStyle(Tokens.Palette.review)
                    }
                }
                Spacer()
                Text(ByteFormat.string(item.allocatedSize)).monospacedDigit()
                Button {
                    withAnimation(Tokens.Motion.ease(reduceMotion)) { expanded = expanded == item.id ? nil : item.id }
                } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About \(item.title)")
            }
            if expanded == item.id {
                ExplanationView(explanation: item.explanation)
                    .padding(.leading, 36)
                HStack {
                    Button("Show in Finder") { Finder.reveal(item.url) }
                    Button("Never Touch This") {
                        model.settings.exclusions.append(item.url.path)
                        model.selectedIDs.remove(item.id)
                    }
                }
                .padding(.leading, 36)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Show in Finder") { Finder.reveal(item.url) }
            Button("Copy Path") { Finder.copy(item.url.path) }
        }
    }
}

// MARK: - Confirm sheet

private struct ConfirmCleanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let items = model.selectedItems
        let permanent = items.filter { $0.deletionMode == .permanent }
        let trash = items.filter { $0.deletionMode == .trash }
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            Text(model.settings.dryRun ? "Dry run" : "Clean \(items.count) items?").font(Tokens.Font.title)
            if model.settings.dryRun {
                Text("Dry run is on. Tidy will check every item and record what it would remove, but delete nothing.")
                    .foregroundStyle(.secondary)
            }
            row(symbol: "trash.slash", title: "Deleted for good",
                detail: "\(permanent.count) Safe caches. Apps rebuild them.",
                bytes: permanent.reduce(0) { $0 + $1.allocatedSize })
            row(symbol: "trash", title: "Moved to the Trash",
                detail: "\(trash.count) items. Space comes back when you empty the Trash.",
                bytes: trash.reduce(0) { $0 + $1.allocatedSize })
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(model.settings.dryRun ? "Run Dry Run" : "Clean") {
                    dismiss()
                    model.clean()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Tokens.Space.l)
        .frame(width: 460)
    }

    private func row(symbol: String, title: String, detail: String, bytes: Int64) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            Image(systemName: symbol).font(.title2).frame(width: 32)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(ByteFormat.string(bytes)).font(Tokens.Font.number)
        }
        .tidyCard()
    }
}
