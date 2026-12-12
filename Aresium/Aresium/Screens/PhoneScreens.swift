import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The own screens, built from Aresium's pieces: the dashboard's rows (`CategoryTile`, `DayTile`, the metrics
// of `ValueRow` and the payment list: 38 pt tiles, 14.5 pt titles, 12.5 pt lines; the website's `.cat-row` and
// `.txn-row`), the Settings pieces (`SettingsSection`, glass cards, `FormNote`, `FormButtonStyle`) and Aresium's palette.
// Ink only: the only colours are the dashboard's expense and income (categories have none). The logic is in Model/
// (PhoneStoreHolder, CategoryPickerModel, PhoneDataModel). An unknown bank's file has its own window (FileCheck*.swift).

/// The file types phone mode imports: bank CSVs, CAMT XML, MT940 (`.sta`, `.mt940`, `.txt`), ZIP (a bank's statements
/// packed together, as Sparkassen send CAMT) and Excel (`.xlsx`; an old `.xls` is taken so the engine can say to save it
/// as `.xlsx` or CSV, rather than the picker greying it out).
enum PhoneImportTypes {
    // The pickers accept PDFs so the result can explain where to get a readable file.
    static var all: [UTType] { [.commaSeparatedText, .xml, .mt940, .plainText, .zip, .xlsx, .xls, .pdf] }
}

extension UTType {
    /// MT940 statements (`.sta`, `.mt940`), declared in Info.plist (`UTImportedTypeDeclarations`), so the share sheet
    /// offers Aresium for them.
    static let mt940 = UTType(importedAs: "de.ares-empire.aresium.mt940", conformingTo: .plainText)
    /// Excel workbooks: the system's own types (`UTType` has no named constants for them).
    static let xlsx = UTType("org.openxmlformats.spreadsheetml.sheet") ?? UTType(filenameExtension: "xlsx") ?? .data
    static let xls = UTType("com.microsoft.excel.xls") ?? UTType(filenameExtension: "xls") ?? .data
}

/// The line between rows that start with a 38 pt tile: it begins under the row's words, as iOS's own lists do.
struct TileRowDivider: View {
    var body: some View { SettingsDivider().padding(.leading, 48) }
}

// MARK: - opening the store

/// While the phone's store opens (a moment at launch), or when it did not open: a calm centred state (a mark in a thin
/// circle, as `CalmDone`) with Try again.
struct StoreStatusScreen: View {
    let holder: PhoneStoreHolder
    let palette: Palette

    var body: some View {
        Group {
            switch holder.state {
            case .failed(let message):
                state(symbol: "exclamationmark", title: Text("Aresium could not open your data"),
                      text: Text(verbatim: message))
            default:
                ProgressView().tint(palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func state(symbol: String, title: Text, text: Text) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(palette.card2)
                    Circle().strokeBorder(palette.line, lineWidth: 1)
                    Image(systemName: symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(palette.secondary)
                }
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
                title.font(AppFont.text(20, weight: .bold)).foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center).padding(.top, 22)
                text.font(AppFont.text(14)).foregroundStyle(palette.secondary).lineSpacing(3)
                    .multilineTextAlignment(.center).padding(.top, 10)
                if holder.canRetry {
                    // The header's quiet button look (card and line), with words.
                    Button { Task { await holder.retry() } } label: {
                        Text("Try again").font(AppFont.text(15, weight: .semibold)).foregroundStyle(palette.ink)
                            .padding(.horizontal, 24).frame(minHeight: 44)
                            .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line))
                            .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 26)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 32).padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center)
    }
}

// MARK: - the first screen

/// Phone mode without data (brief 25 (owner, 2026-10-27)): a calm empty state a little above the middle, as the store's
/// own states look (`StoreStatusScreen`: a mark in a thin circle, a title, a line): "No data yet", what Aresium does and
/// that it all stays on this iPhone, then Import data (the main button: Import's menu, `ImportMenu`, whose Choose file
/// opens the file picker; the category picker follows an import that added payments while none is chosen,
/// `ImportStore`) and Start tour (quiet, the header's button look),
/// then two quiet links: How do I get my file? and Restore from an export. It comes back after the tour while there is
/// no data (`MainScreen`). It is the main screen for now, so it ends with the band.
struct PhoneFirstScreen: View {
    let imports: ImportStore
    let palette: Palette
    let band: AresiumBand
    /// Why the last restore did not go through.
    var restoreProblem: String?
    /// Import data: Choose file, Scan receipt, Choose receipt photo.
    let importChoices: ImportChoices
    let startTour: () -> Void
    /// The bank guide (`BankGuideSheet`).
    let openGuide: () -> Void
    let restore: () -> Void
    /// The scroll view's height: the content stands a little above its middle.
    @State private var visibleHeight: CGFloat = 0

    var body: some View {
        WordmarkScrollView {
            content
                .padding(.horizontal, 28).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .frame(minHeight: visibleHeight * 0.82)
                .onGeometryChange(for: CGFloat.self) { $0.bounds(of: .scrollView)?.height ?? 0 } action: {
                    visibleHeight = $0
                }
        } band: { _ in band }
        .scrollBounceBehavior(.always)
    }

    private var content: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(palette.card2)
                Circle().strokeBorder(palette.line, lineWidth: 1)
                Image(systemName: "tray").font(.system(size: 22, weight: .medium)).foregroundStyle(palette.secondary)
            }
            .frame(width: 64, height: 64)
            .accessibilityHidden(true)
            Text("No data yet").font(AppFont.text(21, weight: .bold)).foregroundStyle(palette.ink)
                .multilineTextAlignment(.center).padding(.top, 22)
                .accessibilityAddTraits(.isHeader)
                .modifier(FileDropPoint(on: true))      // a file dropped here is imported (brief 204)
            Text("Aresium sorts the payments from your bank's file into categories and adds them up. Everything stays on this iPhone.")
                .font(AppFont.text(14)).foregroundStyle(palette.secondary).lineSpacing(3)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            VStack(spacing: 10) {
                ImportMenu(choices: importChoices) {
                    BusyLabel(text: imports.isBusy ? Text("Reading the file…") : Text("Import data"), busy: imports.isBusy)
                }
                .buttonStyle(FormButtonStyle(accent: nil, busy: imports.isBusy))
                .allowsHitTesting(!imports.isBusy)
                // The header's quiet button look (card and line), with words.
                Button(action: startTour) {
                    Text("Start tour").font(AppFont.text(15, weight: .semibold)).foregroundStyle(palette.ink)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 50)
                        .background(palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.line))
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 360)
            .padding(.top, 28)
            VStack(spacing: 2) {
                GuideLink(tint: palette.secondary, action: openGuide)
                Button(action: restore) {
                    Text("Restore from an export").font(AppFont.text(13.5, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                        .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 18)
            if let restoreProblem { FormProblem(text: restoreProblem).padding(.top, 10).frame(maxWidth: 360) }
        }
    }
}

// MARK: - categories

/// The category picker: the default list by group, each category as the dashboard's rows draw it with a tick on the
/// right and, quietly before it, how many payments it has or would get if ticked; one's own names below; unticking a
/// category with payments asks where they go (`UntickSheet`). Pushed from Settings, or in a sheet after an import that
/// added payments while none is chosen, with a line on top that they are in. Sides (brief 70): one's own rows say their
/// side in a quiet line under the name, which is Apple's menu to switch it; a ticked category offered for the other
/// direction too says so in the same quiet way ("Also for money in"), and every ticked row but a transfer's turns that
/// on or off with its long press; the add row asks the side under its field (spending first).
struct CategoryPickerScreen: View {
    @State var model: CategoryPickerModel
    /// Opened after an import (`ImportStore.asksForCategories`): the line that the payments are in. Kept as it opened, so
    /// the line stays while the sheet goes (the import's flag ends as Done closes it).
    @State private var afterImport: Bool
    var done: (() -> Void)?
    @FocusState private var typing: Bool
    @FocusState private var searching: Bool
    @Environment(\.colorScheme) private var colorScheme

    init(model: CategoryPickerModel, afterImport: Bool = false, done: (() -> Void)? = nil) {
        _model = State(initialValue: model)
        _afterImport = State(initialValue: afterImport)
        self.done = done
    }

    /// What the picker is for; with numbers on the rows, also what they mean.
    private var note: String {
        let note = String(localized: "Tick the categories you use. Aresium sorts payments only into these; what fits none of them waits as Not sorted.")
        guard model.showsCounts else { return note }
        return note + " " + String(localized: "The number by a category is how many of your payments it has, or would get once ticked.")
    }

    var body: some View {
        list
        // Brief 387: the field stays in reach above the list, under the title's bar and with its soft edge.
        .safeAreaBar(edge: .top, spacing: 0) {
            SearchField(text: Binding(get: { model.query }, set: { model.search($0) }), prompt: CategorySearch.prompt(),
                        palette: Palette(theme: colorScheme == .dark ? .dark : .light), focused: $searching)
                .padding(.horizontal, 18).padding(.vertical, 8)
        }
        .background { Ink.background.ignoresSafeArea() }
        .navigationTitle(Text("Categories"))
        .navigationSubtitle(Text("\(model.chosenCount) chosen"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let done {
                ToolbarItem(placement: .confirmationAction) {
                    // Brief 215: with nothing ticked it asks first whether to use the categories that fit.
                    Button("Done") { Task { if await model.closes() { done() } } }
                }
            }
        }
        // The system Back button and its edge swipe stay: a sort still waiting runs as the picker goes.
        .onDisappear { Task { await model.flush() } }
        // In a sheet with nothing ticked and categories that fit, the way out is Done, which asks (brief 215): a swipe
        // down would leave every payment Not sorted without the question.
        .interactiveDismissDisabled(done != nil && model.asksOnDone)
        .tint(Ink.primary)
        .renameCategoryAlert(model)
        .useFittingAlert(model) { done?() }
        .sheet(item: Binding(get: { model.untick }, set: { if $0 == nil { model.cancelUntick() } })) { untick in
            UntickSheet(untick: untick) { model.resolve(moveTo: $0) }
        }
    }

    /// What the list starts with; a search shows what it finds at once.
    @ViewBuilder private var opening: some View {
        if model.findsNothing {
            FormNote(text: CategorySearch.noMatch(model.query)).padding(.top, 8)
                .accessibilityIdentifier("noCategoryFound")
        } else if model.searched.isEmpty {
            if afterImport {
                Text("Your payments are in. Aresium sorts them as you tick.")
                    .font(AppFont.text(14.5, weight: .semibold)).foregroundStyle(Ink.primary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4).padding(.top, 8)
            }
            FormNote(text: note).padding(.top, 8)
            // Brief 387: the quickest start, and the way back to the ones that came to fit since.
            let fitting = model.fitting.count
            if fitting > 0 {
                Button { Task { await model.tickFitting() } } label: {
                    Text(verbatim: ChooseCategoriesWording.useFitting(fitting))
                        .lineLimit(nil).minimumScaleFactor(1).multilineTextAlignment(.center).padding(.vertical, 8)
                }
                .buttonStyle(QuietButtonStyle())
                .padding(.top, 14)
                .accessibilityIdentifier("useFitting")
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    opening
                    ForEach(model.shownGroups) { group in
                        CategoryPickerSection(group: group,
                            counts: model.counts.filter { entry in group.items.contains { $0.id == entry.key } }, model: model)
                            .equatable()
                            .id(group.id)
                    }
                    SettingsSection(String(localized: "Your own")) {
                        ForEach(model.shownCustom) { item in
                            row(item)
                            TileRowDivider()
                        }
                        addRow
                    }
                    .id("picker-own")
                    if let problem = model.problem { FormProblem(text: problem).padding(.top, 12) }
                    else if let notice = model.notice { FormNote(text: notice).padding(.top, 12).accessibilityIdentifier("categoryNotice") }
                }
                .padding(.horizontal, 18).padding(.bottom, 34)
            }
            .task {
                await model.load()
                #if DEBUG
                await debugLaunch(proxy)
                #endif
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    #if DEBUG
    /// Screenshots: `-sampleTick <id,id,…>` ticks those at once, `-sampleUntick <category id>` unticks one (the question
    /// where its payments go), `-categorySearch <text>` searches for it (`-categorySearchAdd` then taps Add),
    /// `-scrollToCategory <id>` scrolls to its row, `-samplePickerDone` then taps Done (with
    /// nothing ticked its question shows; `-sampleFitAnswer use|notNow` answers it).
    private func debugLaunch(_ proxy: ScrollViewProxy) async {
        let arguments = LaunchArguments.current
        func categoryID(_ key: String) -> String { model.list?.id(named: key) ?? key }
        let ticked = Set((model.groups.flatMap(\.items) + model.custom).filter(\.chosen).map(\.id))
        for id in (LaunchArguments.value("-sampleTick") ?? "").split(separator: ",").map(String.init)
        where !ticked.contains(id) { await model.toggle(id) }
        if let index = arguments.firstIndex(of: "-sampleUntick"), arguments.indices.contains(index + 1) {
            await model.toggle(arguments[index + 1])
        }
        if let typed = LaunchArguments.value("-categoryAddName") {
            model.newName = typed
            model.newSide = LaunchArguments.value("-categoryAddSide") == "income" ? .income : .spend
            await model.addCustom()
        }
        if let text = LaunchArguments.value("-categorySearch") { model.search(text) }
        if LaunchArguments.current.contains("-categorySearchAdd") { await model.addCustom() }
        if let key = LaunchArguments.value("-scrollToCategory") {
            let id = categoryID(key)
            try? await Task.sleep(for: .milliseconds(300))
            // A lazy section must exist before ScrollViewReader can address a row inside its card.
            if let group = model.groups.first(where: { $0.items.contains(where: { $0.id == id }) }) {
                proxy.scrollTo(group.id, anchor: .top)
            } else {
                proxy.scrollTo("picker-own", anchor: .top)
            }
            try? await Task.sleep(for: .milliseconds(100))
            proxy.scrollTo(id, anchor: .top)
        }
        if let id = LaunchArguments.value("-renameCategory") {
            try? await Task.sleep(for: .milliseconds(900))
            model.beginRename(categoryID(id))
        }
        if let id = LaunchArguments.value("-removeCategory") {
            try? await Task.sleep(for: .milliseconds(900))
            await model.askToRemove(categoryID(id))
        }
        // Done as a tap does it (brief 215: with nothing ticked it asks first); `-sampleFitAnswer use|notNow` answers.
        if arguments.contains("-samplePickerDone") {
            if await model.closes() { done?(); return }
            try? await Task.sleep(for: .milliseconds(600))
            switch LaunchArguments.value("-sampleFitAnswer") {
            case "use": model.asksToUseFitting = false; if await model.useFitting() { done?() }
            case "notNow": model.asksToUseFitting = false; done?()
            default: break
            }
        }
    }
    #endif

    private func row(_ item: CategoryGroup.Item) -> some View {
        CategoryPickerRow(item: item, count: model.count(of: item.id), model: model).equatable()
    }

    /// A name of one's own: a plus tile, the field with its side under it (as a row's name and side line; spending
    /// first, Apple's menu), Add.
    private var addRow: some View {
        let canAdd = !model.newName.trimmingCharacters(in: .whitespaces).isEmpty && !model.isWorking
        return HStack(spacing: 12) {
            Image(systemName: "plus").font(.system(size: 16, weight: .medium)).foregroundStyle(Ink.secondary)
                .frame(width: 38, height: 38)
                .background(Ink.card2, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Ink.line))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                TextField("", text: $model.newName, prompt: Text("A category of your own").foregroundStyle(Ink.muted))
                    .font(AppFont.text(15)).foregroundStyle(Ink.primary)
                    .textInputAutocapitalization(.sentences)
                    .focused($typing).submitLabel(.done).onSubmit(add)
                Menu {
                    SidePicker(side: $model.newSide)
                } label: {
                    SideLine(side: model.newSide)
                }
                .menuOrder(.fixed)
                .accessibilityLabel(Text(verbatim: CategorySideWording.name(model.newSide)))
                .accessibilityIdentifier("newSide")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Add", action: add)
                .font(AppFont.text(14.5, weight: .semibold)).foregroundStyle(canAdd ? Ink.primary : Ink.muted)
                .buttonStyle(.plain)
                .disabled(!canAdd)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func add() {
        Task { await model.addCustom() }
    }
}

/// A category's side as its row says it (brief 70): the side's name in the rows' quiet line, then "Also for money in" (or
/// out) while it is offered there too; the first line carries Apple's small up-down chevron, so it reads as a choice to
/// tap.
private struct SideLine: View {
    var side: CategorySide?
    var alsoFor: String? = nil

    var body: some View {
        let lines = [side.map { CategorySideWording.name($0) }, alsoFor].compactMap { $0 }
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 4) {
                    Text(verbatim: line)
                    if index == 0 {
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5, weight: .semibold))
                    }
                }
            }
        }
        .font(AppFont.text(12)).foregroundStyle(Ink.muted)
        .lineLimit(1)
        .padding(.vertical, 3).contentShape(Rectangle())
    }
}

/// The two sides as Apple's menu shows a choice (the current one ticked): spending first.
private struct SidePicker: View {
    @Binding var side: CategorySide

    var body: some View {
        Picker(selection: $side) {
            ForEach(CategorySide.allCases, id: \.self) { side in
                Text(verbatim: CategorySideWording.name(side)).tag(side)
            }
        } label: { EmptyView() }
        .pickerStyle(.inline)
    }
}

/// A ticked row's side choices (brief 70), in its side line's menu and its long press: one's own category's side, then
/// whether it is offered for the other direction too.
private struct SideMenuItems: View {
    let item: CategoryGroup.Item
    let model: CategoryPickerModel

    var body: some View {
        if item.choosesSide, let side = item.side {
            SidePicker(side: Binding(get: { side }, set: { new in Task { await model.setSide(new, of: item.id) } }))
            Divider()
        }
        if let side = item.side {
            Toggle(isOn: Binding(get: { item.otherSide },
                                 set: { on in Task { await model.setOtherSide(on, for: item.id) } })) {
                Text(verbatim: CategorySideWording.alsoFor(otherSideOf: side))
            }
            // Apple's own (a tick in the menu): Settings gives its switches the Empire's style, which a menu cannot
            // draw (it showed the item greyed).
            .toggleStyle(.automatic)
        }
    }
}

/// Ticks and count changes redraw only their section and row. Equal sections keep their existing layout.
private struct CategoryPickerSection: View, Equatable {
    let group: CategoryGroup
    let counts: [String: Int]
    let model: CategoryPickerModel

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.group == rhs.group && lhs.counts == rhs.counts && lhs.model === rhs.model
    }

    var body: some View {
        SettingsSection(group.title) {
            ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { TileRowDivider() }
                CategoryPickerRow(item: item, count: counts[item.id], model: model).equatable()
            }
        }
    }
}

private struct CategoryPickerRow: View, Equatable {
    let item: CategoryGroup.Item
    let count: Int?
    let model: CategoryPickerModel
    @Environment(\.dynamicTypeSize) private var typeSize

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item && lhs.count == rhs.count && lhs.model === rhs.model
    }

    var body: some View {
        Group {
            if item.isAlwaysThere {
                // No button: there is nothing to take off (its long press still renames it).
                content.accessibilityElement(children: .combine)
            } else {
                Button { Task { await model.toggle(item.id) } } label: { content }
                    .buttonStyle(SettingsRowStyle())
            }
        }
        .accessibilityAddTraits(item.chosen ? .isSelected : [])
        .accessibilityIdentifier("category-\(item.id)")
        // The side line's menu lies over the row where its hidden copy stands: inside the row's button the button took
        // its tap (and ticked the row off).
        .overlayPreferenceValue(SideLineAnchor.self) { anchor in
            // Only rows with a side line measure anything.
            if let anchor, let line = sideLineContent {
                GeometryReader { proxy in
                    let place = proxy[anchor]
                    Menu {
                        SideMenuItems(item: item, model: model)
                    } label: {
                        line
                    }
                    .menuOrder(.fixed)
                    .accessibilityIdentifier("side-\(item.id)")
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
                }
            }
        }
        .sideMenu(item, model: model)
        .confirmationDialog(model.removal?.title() ?? "",
            isPresented: Binding(get: { model.removal?.id == item.id },
                                 set: { if !$0 && model.removal?.id == item.id { model.cancelRemoval() } }),
            titleVisibility: .visible) {
                if let removal = model.removal, removal.id == item.id {
                    Button(removal.action(), role: .destructive) { Task { await model.remove() } }
                    Button("Cancel", role: .cancel) { model.cancelRemoval() }
                }
            } message: {
                if let removal = model.removal, !removal.message().isEmpty { Text(verbatim: removal.message()) }
            }
    }

    private var content: some View {
        HStack(spacing: 12) {
            CategoryTile(icon: item.look.icon, color: item.look.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name).font(AppFont.text(14.5, weight: .semibold)).foregroundStyle(Ink.primary)
                sideLine
                // Savings & investing (brief 387): why its tick is quiet and takes no tap, in the side line's place.
                if item.isAlwaysThere { Text("Always there").font(AppFont.text(12)).foregroundStyle(Ink.muted) }
                // The largest text sizes: the number under the name, so the name keeps the row's width.
                if typeSize.isAccessibilitySize, let count { countLabel(count) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize, let count { countLabel(count) }
            Image(systemName: item.chosen ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(item.chosen && !item.isAlwaysThere ? Ink.primary : Ink.muted)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// One's own category's side, and "Also for money in" (or out) while it is offered there too: quiet, under the name.
    private var sideLineContent: SideLine? {
        let alsoFor = item.showsOtherSide ? item.side.map { CategorySideWording.alsoFor(otherSideOf: $0) } : nil
        guard item.choosesSide || alsoFor != nil else { return nil }
        return SideLine(side: item.choosesSide ? item.side : nil, alsoFor: alsoFor)
    }

    /// The side line's place in the row: drawn by the menu over the row (`overlayPreferenceValue`), Apple's menu of the
    /// row's side choices, its own tap, not the row's tick.
    @ViewBuilder private var sideLine: some View {
        if let line = sideLineContent {
            line.hidden().anchorPreference(key: SideLineAnchor.self, value: .bounds) { $0 }
        }
    }

    /// How many payments a category has (or would get): a quiet number, read out as "34 payments".
    private func countLabel(_ count: Int) -> some View {
        Text(count, format: .number).font(AppFont.amount(12.5, weight: .medium)).foregroundStyle(Ink.muted)
            .lineLimit(1).fixedSize()
            .accessibilityLabel(Text("\(count) payments"))
    }
}

/// Where a picker row's side line stands, for the menu laid over it.
private struct SideLineAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

private extension View {
    /// A ticked row's long press (brief 70): Apple's context menu with its side choices (`SideMenuItems`), for every
    /// ticked category, including transfers. Unticked rows have no long press.
    @ViewBuilder func sideMenu(_ item: CategoryGroup.Item, model: CategoryPickerModel) -> some View {
        if item.chosen {
            contextMenu {
                Button { model.beginRename(item.id) } label: { Label("Rename…", systemImage: "pencil") }
                if let original = item.originalName {
                    Button { Task { await model.useOriginalName(item.id) } } label: {
                        Text("Use the original name")
                        Text(verbatim: original)
                        Image(systemName: "arrow.uturn.backward")
                    }
                }
                if item.canOfferOtherSide { SideMenuItems(item: item, model: model) }
                if !item.isAlwaysThere {
                    Divider()
                    Button(role: .destructive) { Task { await model.askToRemove(item.id) } } label: {
                        if ChosenCategory.isCustom(item.id) { Label("Delete", systemImage: "trash") }
                        else { Label("Remove", systemImage: "minus.circle") }
                    }
                }
            }
        } else {
            self
        }
    }
}

/// Unticking a category that has payments: where they go, as rows of the picker (Not sorted first, then the other
/// ticked categories). Cancel keeps the category ticked.
private struct UntickSheet: View {
    let untick: CategoryPickerModel.Untick
    let resolve: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        CategoryTile(icon: untick.look.icon, color: untick.look.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: untick.name).font(AppFont.text(17, weight: .semibold))
                                .foregroundStyle(Ink.primary)
                            Text("\(untick.count) payments").font(AppFont.text(12.5)).foregroundStyle(Ink.muted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .padding(.horizontal, 4).padding(.top, 16)
                    SettingsSection(String(localized: "Move its payments to")) {
                        target(untick.notSortedName, look: untick.notSortedLook, id: nil,
                               detail: Text("Aresium sorts them again"))
                        ForEach(untick.targets) { target in
                            TileRowDivider()
                            self.target(target.name, look: target.look, id: target.id)
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .background { Ink.background.ignoresSafeArea() }
            .navigationTitle(Text("Untick \(untick.name)?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(Ink.primary)
        .presentationDetents([.medium, .large])
        .presentationBackground(Ink.background)
    }

    private func target(_ name: String, look: CategoryLook, id: String?, detail: Text? = nil) -> some View {
        Button { resolve(id) } label: {
            HStack(spacing: 12) {
                CategoryTile(icon: look.icon, color: look.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).font(AppFont.text(14.5, weight: .semibold)).foregroundStyle(Ink.primary)
                    if let detail { detail.font(AppFont.text(12.5)).foregroundStyle(Ink.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(SettingsRowStyle())
    }
}

// MARK: - Settings → Aresium

/// Aresium's own section in Settings, : Categories, Export, Restore from an export, a line on where the data
/// is kept, and "Delete Aresium data on this iPhone" apart in the soft red.
struct PhoneSettingsSection: View {
    let holder: PhoneStoreHolder
    @State var data: PhoneDataModel
    let palette: Palette
    @State private var confirmsDelete = false
    @State private var pickingExport = false
    @State private var picker: CategoryPickerModel?
    #if DEBUG
    /// Screenshots: `-openReceipts` opens Receipts at once, `-openCategories` Categories.
    @State private var showsReceipts = LaunchArguments.current.contains("-openReceipts")
    @State private var showsImports = LaunchArguments.current.contains("-openImports")
    @State private var showsCategories = false
    #else
    @State private var showsReceipts = false
    @State private var showsImports = false
    @State private var showsCategories = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(String(localized: "Your data on this iPhone")) {
                if let phone = holder.phone {
                    Button { openCategories() } label: {
                        SettingsRow(title: String(localized: "Categories"), value: String(phone.summary.tickedCategories))
                    }
                    .buttonStyle(SettingsRowStyle())
                    SettingsDivider()
                    Button { showsReceipts = true } label: {
                        SettingsRow(title: String(localized: "Receipts"), value: String(phone.summary.receipts))
                    }
                    .buttonStyle(SettingsRowStyle())
                    SettingsDivider()
                    Button { showsImports = true } label: {
                        SettingsRow(title: String(localized: "Imports"), value: String(phone.summary.imports))
                    }
                    .buttonStyle(SettingsRowStyle())
                    SettingsDivider()
                    OwnNamesSetting(dashboard: holder.dashboard)
                    SettingsDivider()
                    SubtractPaybacksSetting(dashboard: holder.dashboard)
                    SettingsDivider()
                }
                Button { Task { await data.export() } } label: {
                    SettingsRow(title: String(localized: "Export"),
                                subtitle: String(localized: "All your Aresium data as one file"), trailing: .none)
                        .overlay(alignment: .trailing) {
                            if data.isWorking { ProgressView().tint(Ink.secondary).padding(.trailing, 16) }
                        }
                }
                .buttonStyle(SettingsRowStyle())
                .disabled(data.isWorking || holder.phone == nil)
                SettingsDivider()
                Button { pickingExport = true } label: {
                    SettingsRow(title: String(localized: "Restore from an export"),
                                subtitle: data.canRestore ? String(localized: "A file you exported from Aresium before")
                                    : String(localized: "Only while Aresium has no data on this iPhone"),
                                trailing: .none)
                        .opacity(data.canRestore ? 1 : 0.5)
                }
                .buttonStyle(SettingsRowStyle())
                .disabled(data.isWorking || !data.canRestore)
            }
            FormNote(text: String(localized: "Your payments are kept only on this iPhone and in its backup. An export is a copy you keep yourself."))
                .padding(.top, 10)
            VStack(spacing: 0) {
                Button { confirmsDelete = true } label: {
                    SettingsRow(title: String(localized: "Delete Aresium data on this iPhone"), trailing: .none,
                                tint: FormButtonStyle.dangerInk)
                }
                .buttonStyle(SettingsRowStyle())
                .disabled(data.isWorking || holder.phone == nil)
            }
            .glassCard()
            .padding(.top, 16)
            if let message = data.message { FormNote(text: message).padding(.top, 10) }
            if let problem = data.problem { FormProblem(text: problem).padding(.top, 10) }
        }
        .navigationDestination(isPresented: $showsCategories) {
            if let picker {
                CategoryPickerScreen(model: picker)
            }
        }
        #if DEBUG
        .task { if LaunchArguments.current.contains("-openCategories") && picker == nil { openCategories() } }
        #endif
        .navigationDestination(isPresented: $showsReceipts) {
            if let phone = holder.phone {
                ReceiptListView(phone: phone, palette: palette) { await holder.dashboard.reloadAfterTransactionChange() }
            }
        }
        .navigationDestination(isPresented: $showsImports) {
            if let phone = holder.phone {
                ImportHistoryScreen(phone: phone) { await holder.dashboard.reloadAfterTransactionChange() }
            }
        }
        .onAppear {
            // Numbers' way to Imports while no payment counts (brief 426d): Settings opens on it.
            guard data.opensImports else { return }
            data.opensImports = false
            showsImports = true
        }
        .confirmationDialog(Text("Delete Aresium data on this iPhone?"), isPresented: $confirmsDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await data.deleteAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your payments, receipts, categories and learned sorting on this iPhone go for good. Export them first to keep a copy.")
        }
        .sheet(item: Binding(get: { data.exportFile }, set: { if $0 == nil { data.exportClosed() } })) { file in
            ShareSheet(url: file.url) { data.exportClosed() }
        }
        .fileImporter(isPresented: $pickingExport, allowedContentTypes: [.json]) { result in
            if case let .success(url) = result { Task { await data.restore(from: url) } }
        }
    }

    private func openCategories() {
        guard let phone = holder.phone else { return }
        picker = CategoryPickerModel(phone: phone) { await holder.dashboard.reloadAfterTransactionChange() }
        showsCategories = true
    }
}

/// Settings → Your data on this iPhone → Own names (brief 44): on, payments show the names given them; off,
/// the banks' names, and the names given are kept. A switch in the Lock's look. It goes through
/// `DashboardStore.setOwnNames`, which keeps the setting and builds the dashboard and the widget again.
struct OwnNamesSetting: View {
    let dashboard: DashboardStore

    var body: some View {
        OwnNamesRow(isOn: Binding(get: { dashboard.ownNames },
                                  set: { on in Task { await dashboard.setOwnNames(on) } }))
    }
}

/// The Own names switch as Settings draws it (one place for its words and look): the person's Settings binds it to the
/// setting, the tour's Settings shows it as a picture of the tour's own (brief 59).
struct OwnNamesRow: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Own names").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                Text("Off: the banks' names show. Yours are kept.").font(AppFont.text(12)).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
        .accessibilityIdentifier("ownNames")
    }
}

/// Settings → Your data on this iPhone → Take off money paid back (brief 314): on, a linked payback comes off spending
/// and is not income; off, both payments count as the bank booked them, and the links stay.
struct SubtractPaybacksSetting: View {
    let dashboard: DashboardStore

    var body: some View {
        Toggle(isOn: Binding(get: { dashboard.subtractPaybacks },
                             set: { on in Task { await dashboard.setSubtractPaybacks(on) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Take off money paid back").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                Text("Off counts linked payments as the bank booked them.").font(AppFont.text(12))
                    .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
        .accessibilityIdentifier("subtractPaybacks")
    }
}

/// The system share sheet for one file.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let finished: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in finished() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
