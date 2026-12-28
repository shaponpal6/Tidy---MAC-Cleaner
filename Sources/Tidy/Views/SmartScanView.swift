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
        .confirmationDialog("Stop these background helpers?",
                            isPresented: Binding(get: { model.stopRequest != nil }, set: { if !$0 { model.stopRequest = nil } }),
                            presenting: model.stopRequest) { request in
            Button("Stop \(request.processes.count) and Scan Again", role: .destructive) { model.confirmStop(request) }
            Button("Cancel", role: .cancel) { model.stopRequest = nil }
        } message: { request in
            Text(request.processes.prefix(8).map { "• \($0.title)\($0.folder.isEmpty || $0.folder == "/" ? "" : " in \($0.folder)")" }.joined(separator: "\n")
                 + (request.processes.count > 8 ? "\n…and \(request.processes.count - 8) more" : "")
                 + "\n\nA build or website that is running now will stop. You can start it again any time.")
        }
        .confirmationDialog(quitTitle, isPresented: Binding(get: { model.quitRequest != nil },
                                                          set: { if !$0 { model.quitRequest = nil } }),
                            presenting: model.quitRequest) { request in
            Button("Quit and Scan Again") { model.confirmQuit(request) }
            Button("Cancel", role: .cancel) { model.quitRequest = nil }
        } message: { request in
            Text("Tidy will ask \(request.names.joined(separator: ", ")) to quit normally, so it can ask you to save anything open. Then Tidy scans again. Nothing is deleted until you press Clean. About \(ByteFormat.string(request.bytes)) is waiting on this app.")
        }
    }

    private var quitTitle: String {
        guard let request = model.quitRequest else { return "Quit app?".tr }
        return String(localized: "Quit \(request.names.joined(separator: ", "))?")
    }

    // MARK: Idle

    private var idle: some View {
        VStack(spacing: Tokens.Space.m) {
            IconTile(symbol: "sparkles", color: SidebarSection.smartScan.color, size: 84)
            Text("Find cache files").font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Tidy looks only where your installed apps and tools keep caches. Your own files are never touched, and nothing is removed until you say yes.")
                .font(.title3).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 520)
            Button { model.startScan() } label: { Label("Scan Caches", systemImage: "sparkle.magnifyingglass") }
                .buttonStyle(.tidy(large: true))
                .keyboardShortcut(.defaultAction)
                .padding(.top, Tokens.Space.s)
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
            Text(model.currentRule.isEmpty ? "Getting ready…".tr : "Looking at: ".tr + model.currentRule).font(.headline)
            Text(model.currentPath)
                .font(.caption2.monospaced()).foregroundStyle(.tertiary)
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
                        blockedApps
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
                Button(model.settings.dryRun ? "Practice Run…" : "Remove…") { confirming = true }
                    .buttonStyle(.tidy(large: true))
                    .disabled(model.selectedItems.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    private var summaryHeader: some View {
        let report = model.report
        return HStack(spacing: Tokens.Space.m) {
            stat("Safe", report?.total(tier: .safe) ?? 0, .safe)
            stat("Check first", report?.total(tier: .review) ?? 0, .review)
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

    /// Apps whose caches were skipped because they are open. Quitting is
    /// offered, never done without the user's yes.
    @ViewBuilder private var blockedApps: some View {
        if let report = model.report, report.blockedBytes > 0 {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Label("\(ByteFormat.string(report.blockedBytes)) can be freed once these apps are closed", systemImage: "pause.circle")
                    .font(.headline)
                Text("These apps are running right now, so their files cannot be picked yet. Close the app (or press Quit), and Tidy scans again so you can select them.")
                    .font(.caption).foregroundStyle(.secondary)
                let owners = report.blockingOwners
                ForEach(0..<owners.count, id: \.self) { index in
                    HStack {
                        Text(owners[index].owner.capitalized)
                        Spacer()
                        Text(ByteFormat.string(owners[index].bytes)).monospacedDigit().foregroundStyle(.secondary)
                        Button("Quit…") { model.askToQuit(owner: owners[index].owner) }.buttonStyle(.tidySecondary)
                    }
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
                Button {
                    guard interactive else { return }
                    withAnimation(Tokens.Motion.spring(reduceMotion)) { model.openCategory = category }
                } label: {
                    CategoryCard(category: category, interactive: interactive)
                }
                    .buttonStyle(.plain)
                    .matchedGeometryEffect(id: category, in: cards, isSource: model.openCategory == nil)
                    .transition(Tokens.Motion.appear(reduceMotion))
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
                            Text("\(result.skipped.count) left alone").font(.headline)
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
                TotalsCard(entries: model.historyEntries)
                HStack {
                    Button("View History") { model.selection = .history }.buttonStyle(.tidySecondary)
                    if !model.undoableItems.isEmpty {
                        Button("Undo (Put Back \(model.undoableItems.count))", systemImage: "arrow.uturn.backward") { model.undoLastClean() }.buttonStyle(.tidySecondary)
                    }
                    Button("Start Over") { model.resetScan() }.buttonStyle(.tidySecondary)
                    Button("Back to Results", systemImage: "chevron.left") { model.backToResults() }
                        .buttonStyle(.tidy)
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
            IconTile(symbol: category.symbol, color: category.color, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.displayName).font(.headline)
                Text(items.isEmpty ? "Nothing found" : "\(items.count) thing\(plural(items.count)) found")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                RollingBytes(bytes: total)
                if interactive {
                    Text(selected > 0 ? "\(ByteFormat.string(selected)) ticked" : "none ticked").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if interactive { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
        }
        .tidyCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
        @Bindable var model = model
        let items = model.visibleItems(in: category)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(Tokens.Motion.spring(reduceMotion)) { model.openCategory = nil }
                } label: { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.tidySecondary)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                TextField("Search", text: $model.scanSearch)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                Picker("Sort", selection: $model.scanSort) {
                    ForEach(ScanSort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Menu("Tick") {
                    Button("Tick all Safe") { model.setAll(in: category, tier: .safe, selected: true) }
                    Button("Tick all Check-first") { model.setAll(in: category, tier: .review, selected: true) }
                    Divider()
                    Button("Untick all") {
                        model.setAll(in: category, tier: .safe, selected: false)
                        model.setAll(in: category, tier: .review, selected: false)
                    }
                }
                .fixedSize()
            }
            .padding(Tokens.Space.s)
            HStack {
                IconTile(symbol: category.symbol, color: category.color, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.displayName).font(Tokens.Font.title)
                    Text(category.summary).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                RollingBytes(bytes: items.reduce(0) { $0 + $1.allocatedSize })
            }
            .padding(.horizontal, Tokens.Space.s)
            .matchedGeometryEffect(id: category, in: namespace, isSource: true)
            SelectAllBar(ids: items.filter(\.isCleanable).map(\.id), selection: $model.selectedIDs)
                .padding(.top, Tokens.Space.xs)
            List {
                ForEach([Tier.safe, .review, .locked], id: \.self) { tier in
                    let rows = items.filter { $0.tier == tier }
                    if !rows.isEmpty {
                        Section {
                            ForEach(groups(rows)) { group in
                                if group.items.count == 1 {
                                    row(group.items[0])
                                } else {
                                    groupRow(group)
                                }
                            }
                        } header: {
                            HStack { TierBadge(tier: tier); Text(sectionNote(tier)).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .animation(Tokens.Motion.spring(reduceMotion), value: items)
        }
    }

    /// Rows with the same plain name are shown as one row that opens.
    private func groups(_ rows: [JunkItem]) -> [ItemGroup] {
        var order: [String] = []
        var found: [String: [JunkItem]] = [:]
        for item in rows {
            if found[item.plainTitle] == nil { order.append(item.plainTitle) }
            found[item.plainTitle, default: []].append(item)
        }
        return order.map { ItemGroup(id: $0, items: found[$0] ?? []) }
    }

    private func groupRow(_ group: ItemGroup) -> some View {
        let cleanable = group.items.filter(\.isCleanable).map(\.id)
        let all = !cleanable.isEmpty && cleanable.allSatisfy { model.selectedIDs.contains($0) }
        return DisclosureGroup {
            ForEach(group.items) { row($0) }
        } label: {
            HStack(spacing: Tokens.Space.s) {
                Toggle("", isOn: Binding(get: { all }, set: { on in
                    if on { model.selectedIDs.formUnion(cleanable) } else { model.selectedIDs.subtract(cleanable) }
                }))
                .toggleStyle(.checkbox).labelsHidden().disabled(cleanable.isEmpty)
                .accessibilityLabel("Select all \(group.id)")
                IconTile(symbol: category.symbol, color: category.color, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.id).font(.body.weight(.medium))
                    Text("\(group.items.count) places · \(group.items.filter { model.selectedIDs.contains($0.id) }.count) ticked")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                SizePill(bytes: group.items.reduce(0) { $0 + $1.allocatedSize })
                TrashButton(items: group.items)
            }
        }
    }

    private func sectionNote(_ tier: Tier) -> String {
        switch tier {
        case .safe: model.settings.alwaysUseTrash ? "Ticked for you. Moved to the Trash. Apps rebuild these.".tr : "Ticked for you. Apps rebuild these by themselves.".tr
        case .review: "Not ticked for you. Look at each one before you tick it.".tr
        default: "Tidy will not remove these.".tr
        }
    }

    private func row(_ item: JunkItem) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            HStack(spacing: Tokens.Space.s) {
                Toggle("", isOn: Binding(get: { model.selectedIDs.contains(item.id) },
                                         set: { _ in model.toggle(item) }))
                    .labelsHidden()
                    .disabled(!item.isCleanable)
                    .accessibilityLabel("Select \(item.plainTitle)")
                IconTile(symbol: category.symbol, color: category.color, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.plainTitle).font(.body.weight(.medium))
                        if let q = item.plainQualifier {
                            Text(q).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Text(item.plainDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if let reason = item.blockedReason {
                        HStack(spacing: Tokens.Space.xs) {
                            Label(reason.tr, systemImage: "pause.circle").font(.caption).foregroundStyle(Tokens.Palette.review)
                            if let owner = item.blockedOwner {
                                Button("Quit app…") { model.askToQuit(owner: owner) }
                                    .buttonStyle(.link).font(.caption)
                            }
                        }
                    }
                }
                Spacer()
                SizePill(bytes: item.allocatedSize)
                TrashButton(items: [item])
                Button {
                    withAnimation(Tokens.Motion.ease(reduceMotion)) { expanded = expanded == item.id ? nil : item.id }
                } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.tidyIcon)
                    .accessibilityLabel("About \(item.plainTitle)")
                    .help("About \(item.plainTitle)")
            }
            if expanded == item.id {
                ExplanationView(explanation: item.explanation)
                    .padding(.leading, 36)
                Text(item.subtitle).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle).padding(.leading, 36)
                HStack {
                    Button("Show in Finder") { Finder.reveal(item.url) }
                    Button("Never Remove This") {
                        if !model.settings.exclusions.contains(item.url.path) { model.settings.exclusions.append(item.url.path) }
                        model.selectedIDs.remove(item.id)
                    }
                }
                .padding(.leading, 36)
                .buttonStyle(.tidySecondary)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Show in Finder") { Finder.reveal(item.url) }
            Button("Copy Path") { Finder.copy(item.url.path) }
        }
    }
}

private struct ItemGroup: Identifiable {
    let id: String
    let items: [JunkItem]
}

// MARK: - Confirm sheet

/// The last look before anything is removed. Nothing happens until the
/// user presses the button here.
private struct ConfirmCleanSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showReview = false

    var body: some View {
        let items = model.selectedItems
        let toTrash: (JunkItem) -> Bool = { item in
            item.deletionMode == .trash ||
                (model.settings.alwaysUseTrash && item.deletionMode == .permanent && item.tier == .safe)
        }
        let permanent = items.filter { $0.deletionMode == .permanent && !toTrash($0) }
        let trash = items.filter(toTrash)
        let review = items.filter { $0.tier == .review }
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            Text(model.settings.dryRun ? "Practice run".tr : String(localized: "Remove \(items.count) item\(plural(items.count))?")).font(Tokens.Font.title)
            if model.settings.dryRun {
                VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                    Text("Practice mode is on. Tidy will check every item and record what it would remove, but delete nothing.")
                        .foregroundStyle(.secondary)
                    Button("Turn Off Practice Mode") { model.settings.dryRun = false }
                        .buttonStyle(.tidySecondary)
                }
            }
            if !permanent.isEmpty {
                row(symbol: "trash.slash", title: "Removed for good".tr,
                    detail: String(localized: "\(permanent.count) things your apps rebuild by themselves."),
                    bytes: permanent.reduce(0) { $0 + $1.allocatedSize })
            }
            if !trash.isEmpty {
                row(symbol: "trash", title: "Moved to the Trash".tr,
                    detail: String(localized: "\(trash.count) things. You can put them back from History or the Trash. The space comes back when you empty the Trash."),
                    bytes: trash.reduce(0) { $0 + $1.allocatedSize })
            }
            if !review.isEmpty {
                DisclosureGroup("You also picked \(review.count) \"check first\" item\(plural(review.count))", isExpanded: $showReview) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(review) { item in
                                HStack {
                                    Text(item.plainTitle).lineLimit(1)
                                    Spacer()
                                    Text(ByteFormat.string(item.allocatedSize)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .font(.callout)
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.tidySecondary).keyboardShortcut(.cancelAction)
                Button(model.settings.dryRun ? "Run Practice".tr : "Remove Now".tr) {
                    dismiss()
                    model.clean()
                }
                .buttonStyle(.tidy)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Tokens.Space.l)
        .frame(width: 480)
    }

    private func row(symbol: String, title: String, detail: String, bytes: Int64) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            Image(systemName: symbol).font(.title2).frame(width: 32)
            VStack(alignment: .leading) {
                Text(title.tr).font(.headline)
                Text(detail.tr).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(ByteFormat.string(bytes)).font(Tokens.Font.number)
        }
        .tidyCard()
    }
}

/// A checkmark list row: coloured tick, normal text.
struct CheckLabelStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.foregroundStyle(color).font(.caption)
            configuration.title
        }
    }
}
