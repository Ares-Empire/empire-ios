import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    /// The lock's window (one per launch, `AresiumApp`), and through it the lock.
    let lockWindow: LockWindow
    private var lock: AppLock { lockWindow.lock }
    @State private var store: DashboardStore
    @State private var imports: ImportStore
    /// Opens and holds the iPhone's data.
    @State private var holder: PhoneStoreHolder
    /// The export, restore and delete (Settings and the first screen).
    @State private var phoneData: PhoneDataModel
    /// Unknown banks' formats and the names of banks the guide does not know, on their way to us; what could not go at
    /// once is sent again at the start and on return (`BankOutbox`).
    @State private var outbox: BankOutbox
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @AppStorage(ThemeState.preferenceKey) private var rememberedRed = false
    /// The dashboard's layout (Settings → Dashboard → Layout, brief 390), kept across launches.
    @State private var layout: LayoutChoice
    /// The chooser of the layouts while it is open, over the start screen or over Settings.
    @State private var chooser: LayoutChooser?
    /// Where the start screen's lists rest, for the chooser's card of the layout in use.
    @State private var startScroll = StartScroll()
    /// Settings → Dashboard → the graph moving away while its list scrolls (brief 56), on by default.
    @AppStorage(GraphMotionSetting.key) private var graphMoves = GraphMotionSetting.movesByDefault
    /// Light or dark as Settings → Appearance (or the iPhone) says; red mode shows over it.
    @Environment(\.appearanceScheme) private var appearanceScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var theme: ThemeState
    private let pausedIntroProgress: Double?
    private let messagesActive: Bool
    /// Where the person's dashboard is (pushed screens, Current/Overview, the page, the open payment).
    @State private var place = DashboardPlace()
    /// The tour, while it runs in place of the dashboard (on a made-up store of its own, `TourModel`).
    @State private var tour: TourModel?
    /// "How do I get my file?" as a sheet (the first screen, an empty dashboard).
    @State private var showsGuide = false
    /// Files picked in the guide, imported once its sheet (or Settings) has closed, so the import's own sheets can show.
    @State private var pickedInGuide: [URL] = []
    @State private var sampleActive: Bool
    /// DEBUG `-samplePhone` / `-samplePhoneEmpty`: an isolated store on made-up data.
    @State private var samplePhone: Bool
    /// Files shared into Aresium (or dropped on it) while it was locked: imported once it is unlocked.
    @State private var heldFiles: [URL] = []
    @State private var heldFilesGeneration = 0
    @State private var heldLink: URL?
    @State private var showsSettings = false
    /// Import data's file picker (the first screen). The category picker follows an import that added payments while
    /// none is chosen (`ImportStore.asksForCategories`).
    @State private var picksFiles = false
    /// Import's receipts : the document scanner, the photo picker and the sheet that reads, checks and keeps
    /// the receipt.
    @State private var receipts: ReceiptCaptureModel
    /// The after-import question shown now ("Is this the same payment?"), so closing it lets only that receipt wait.
    @State private var askedReceipt: String?
    /// Import → Add cash (brief 33): the window for a hand entry, while it is open.
    @State private var cashEntry: CashEntryModel?
    @State private var restoringExport = false
    /// Where the band was when it was tapped (from the screen's bottom edge to its word), so the intro's word lands
    /// there; nil when the header started the transition.
    @State private var bandLanding: CGFloat?
    private var base: AppTheme { appearanceScheme == .light ? .light : .dark }
    private var shownTheme: AppTheme { theme.theme(over: base) }
    private var palette: Palette { Palette(theme: shownTheme) }

    /// These models also serve work started by the previous view tree after an in-app language change.
    private struct StoreModels {
        let holder: PhoneStoreHolder
        let imports: ImportStore
        let outbox: BankOutbox
        let phoneData: PhoneDataModel
        let receipts: ReceiptCaptureModel

        init(dashboard: DashboardStore, outbox: BankOutbox) {
            self.outbox = outbox
            imports = ImportStore(dashboard: dashboard, outbox: outbox)
            holder = PhoneStoreHolder(dashboard: dashboard, imports: imports, outbox: outbox)
            phoneData = PhoneDataModel(holder: holder)
            receipts = ReceiptCaptureModel { [holder] in holder.phone }
            holder.onStoreDeletionStarted = { [weak receipts] in receipts?.storeDeletionStarted() }
            holder.onStoreDeleted = { [weak phoneData] in
                phoneData?.exportClosed()
                ImportFileReader.clearInbox()
            }
            // A kept receipt has a line in the import result and a fresh dashboard.
            receipts.saved = { [imports] line in
                imports.show(line, success: true)
                await dashboard.reloadAfterTransactionChange()
            }
        }
    }

    private static let liveModels = StoreModels(
        dashboard: DashboardStore(widgetPublisher: WidgetSnapshotPublisher(),
                                  sums: PaymentSums(defaults: .standard), clock: Date.init),
        outbox: BankOutbox(file: PhoneStorage.standard.bankOutboxURL)
    )

    init(lockWindow: LockWindow, arguments: [String] = LaunchArguments.current) {
        self.lockWindow = lockWindow
        var sample = false
        var phoneSample = false
        #if DEBUG
        phoneSample = arguments.contains("-samplePhone") || arguments.contains("-samplePhoneEmpty")
        sample = arguments.contains("-sampleData") || phoneSample
        let debugLaunch = DebugLaunch.isTesting || sample
        #endif
        var initialTheme = ThemeState(red: UserDefaults.standard.bool(forKey: ThemeState.preferenceKey))
        var pausedProgress: Double?
        #if DEBUG
        if sample {
            // Light or dark in screenshots: `-appearance light|dark`.
            initialTheme = ThemeState(red: arguments.contains("-sampleRed"))
            if let index = arguments.firstIndex(of: "-sampleIntroProgress"), arguments.indices.contains(index + 1),
               let progress = Double(arguments[index + 1]), progress.isFinite {
                let clamped = min(1, max(0, progress))
                pausedProgress = clamped
                initialTheme.send(.band, reduceMotion: false)
                initialTheme.advance(to: clamped)
            }
        }
        if sample, arguments.contains("-sampleIntro"), pausedProgress == nil {
            initialTheme.send(.band, reduceMotion: false)
        }
        #endif
        _theme = State(initialValue: initialTheme)
        pausedIntroProgress = pausedProgress
        let models: StoreModels
        #if DEBUG
        messagesActive = !debugLaunch
        if debugLaunch {
            let fixture = sample && !phoneSample ? (try? Dashboard.sample()) : nil
            let sums = PaymentSums(choices: SumChoices(everywhere: LaunchArguments.value("-sampleSums") == "on"))
            let pinned = LaunchArguments.value("-openedOn").flatMap { ReceiptDay.date($0) }
            let clock: () -> Date = pinned.map { day in { day } } ?? Date.init
            let dashboard = DashboardStore(sample: fixture, widgetPublisher: .temporary(), sums: sums, clock: clock)
            models = StoreModels(dashboard: dashboard, outbox: .sample())
        } else {
            models = Self.liveModels
        }
        #else
        messagesActive = true
        models = Self.liveModels
        #endif
        _receipts = State(initialValue: models.receipts)
        _layout = State(initialValue: .forLaunch(arguments: arguments))
        _store = State(initialValue: models.holder.dashboard)
        _imports = State(initialValue: models.imports)
        _holder = State(initialValue: models.holder)
        _phoneData = State(initialValue: models.phoneData)
        _outbox = State(initialValue: models.outbox)
        _sampleActive = State(initialValue: sample)
        _samplePhone = State(initialValue: phoneSample)
        #if DEBUG
        if phoneSample, let index = arguments.firstIndex(of: "-openSheet"), arguments.indices.contains(index + 1) {
            _showsSettings = State(initialValue: arguments[index + 1] == "settings")
        }
        if phoneSample {
            // Screenshots: `-sampleOverview` (Overview, not Current), `-sampleCategory`. They show the same in every layout
            // (`-layout numbers|categories|graph`, else the one in use; `DashboardPlace.arrange`).
            // `-sampleIncome`: the income side, also for `-sampleCategory` (a payment of money in, brief 70).
            let side: DashboardSide = arguments.contains("-sampleIncome") ? .income : .expenses
            var place = DashboardPlace(current: !arguments.contains("-sampleOverview"), side: side)
            if let index = arguments.firstIndex(of: "-sampleCategory"), arguments.indices.contains(index + 1) {
                place.path = [DashboardRoute(category: arguments[index + 1], side: side)]
                if let month = arguments.firstIndex(of: "-sampleMonth"), arguments.indices.contains(month + 1) {
                    var list = DashboardRoute(category: arguments[index + 1], side: side, month: arguments[month + 1])
                    // Brief 387: Own transfers' or Savings & investing's list, as its row under "Not counted" opens it.
                    list.notCounted = arguments.contains("-sampleNotCountedList")
                    place.path.append(list)
                }
            }
            // `-openMonthPage <YYYY-MM>`: that month's page, as a tap on Overview's graph opens it (brief 56).
            if let month = LaunchArguments.value("-openMonthPage") {
                place.current = false
                place.path = [DashboardRoute(monthPage: month, side: .expenses)]
            }
            // Brief 77: `-openDay <YYYY-MM-DD>` that day's page, as a tap on its point opens it (`-daySide income` on
            // the income side); `-openSearch` the search (`-searchText <text>` typed in it).
            if let day = LaunchArguments.value("-openDay") {
                let side: DashboardSide = LaunchArguments.value("-daySide") == "income" ? .income : .expenses
                place.day = DayRoute(date: day, side: side)
            }
            if arguments.contains("-openSearch") { place.path = [.search] }
            // Brief 209: `-openFixedCosts expenses|income` the fixed costs page (Regular income) over Overview, as its
            // line opens it (`-fixedCostOut <text>` then takes one out).
            if let opened = LaunchArguments.value("-openFixedCosts") {
                let side: DashboardSide = opened == "income" ? .income : .expenses
                place.current = false
                place.side = side
                place.path = [.fixedCosts(side)]
            }
            // `-openCash`: the Cash page (this month's; `-cashMonth <YYYY-MM>` another; with `-sampleOverview` its months).
            if arguments.contains("-openCash") {
                let month = LaunchArguments.value("-cashMonth") ?? String(LedgerExport.day(.now).prefix(7))
                place.path = [DashboardRoute(category: "", side: .expenses, month: place.current ? month : nil, cash: true)]
            }
            place.arrange(for: LayoutChoice.forLaunch(arguments: arguments).layout)
            _place = State(initialValue: place)
        }
        // Screenshots: `-openGuide list|<bank id>` (the guide), `-tour <step>` (the tour at that step, 1–25).
        if sample, LaunchArguments.value("-openGuide") != nil { _showsGuide = State(initialValue: true) }
        if sample { models.holder.holdForSample() }
        if sample && !phoneSample {
            if let index = arguments.firstIndex(of: "-openSheet"), arguments.indices.contains(index + 1) {
                _showsSettings = State(initialValue: arguments[index + 1] == "settings")
            }
            if arguments.contains("-sampleImportFailed") { models.imports.seedDebugImportFailure() }
            if arguments.contains("-sampleImportResult") {
                models.imports.show("12 new transactions imported · 1 skipped", success: true)
            }
            let side: DashboardSide = arguments.contains("-sampleIncome") ? .income : .expenses
            var place = DashboardPlace(current: !arguments.contains("-sampleOverview"), side: side)
            if let index = arguments.firstIndex(of: "-sampleCategory"), arguments.indices.contains(index + 1) {
                let name = arguments[index + 1]
                var routes = [DashboardRoute(category: name, side: side)]
                if let index = arguments.firstIndex(of: "-sampleMonth"), arguments.indices.contains(index + 1) {
                    routes.append(DashboardRoute(category: name, side: side, month: arguments[index + 1]))
                }
                place.path = routes
            }
            place.arrange(for: LayoutChoice.forLaunch(arguments: arguments).layout)
            _place = State(initialValue: place)
        }
        #endif
    }

    var body: some View {
        GeometryReader { geometry in
            Group {
                switch mainScreen {
                case .tour:
                    // The tour in place of the dashboard; the person's own stays as it was, untouched.
                    if let tour {
                        TourScreen(tour: tour, palette: palette, band: tourBand(in: geometry)) { route, openSettings in
                            header(route, in: tour.world?.dashboard, imports: route == nil ? tourImport(tour) : nil,
                                   search: route == nil ? tourSearch(tour) : nil, openSettings: openSettings)
                        }
                        .transition(.opacity)
                    }
                case .opening:
                    // The phone's store is opening, or did not open.
                    VStack(spacing: 0) {
                        header()
                        StoreStatusScreen(holder: holder, palette: palette)
                    }
                case .firstScreen, .dashboard:
                    DashboardStack(store: store, palette: palette, place: $place, layout: layout.layout,
                                   graphMoves: graphMoves, band: band(in: geometry),
                                   chooseLayout: offersChooser ? { openChooser(from: .start) } : nil) { route in
                        // The import button beside the gear on the start screen's title row (brief 56), only where the
                        // dashboard shows (the first screen has its own Import data); the search beside it (brief 77).
                        let start = route == nil && mainScreen == .dashboard
                        header(route, imports: start ? dashboardImport : nil,
                               search: start && store.offersSearch ? { place.open(.search) } : nil,
                               dropPoint: takesDrops,
                               chooseLayout: start && offersChooser ? { openChooser(from: .start) } : nil)
                    } root: {
                        switch mainScreen {
                        case .firstScreen:
                            PhoneFirstScreen(imports: imports, palette: palette, band: band(in: geometry),
                                             restoreProblem: phoneData.problem, importChoices: phoneImportChoices,
                                             startTour: startTour, openGuide: { showsGuide = true },
                                             restore: { restoringExport = true })
                        default:
                            StartScreen(store: store, palette: palette, current: $place.current,
                                        side: $place.side, layout: layout.layout, graphMoves: graphMoves,
                                        band: band(in: geometry), rest: .keeps(startScroll),
                                        openGuide: { showsGuide = true },
                                        openDay: { place.day = $0 },
                                        openCategories: { place.choosesCategories = true }) {
                                place.path.append($0)
                            }
                        }
                    }
                }
            }
            .foregroundStyle(palette.ink).background { Wall(palette: palette) }
            .holdsColorScheme(palette.red ? .dark : nil)      // red mode: dark status bar, sheets and keyboard
            .allowsHitTesting(!theme.isAnimating)
            .overlay {
                if let transition = theme.transition {
                    // Without a tapped band (the header, the DEBUG intro arguments): where the band sits at the end.
                    AresiumIntro(transition: transition, target: transition.entering ? .red : base,
                                 landing: bandLanding ?? geometry.safeAreaInsets.bottom + WordmarkEnd.below,
                                 pausedProgress: pausedIntroProgress)
                        .id(transition.id)
                }
            }
            .task(id: theme.transition?.id) { await runTransition() }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced { theme.finishImmediately() }
            }
            .onChange(of: theme.red) { _, red in
                if !store.isSample { rememberedRed = red }
                store.setWidgetRedMode(red)
            }
            .task(id: locale) {
                guard !sampleActive else { return }
                if holder.state == .open {
                    // A language restart keeps the store and builds its dashboard in the new language.
                    store.showReview(month: nil)
                    await store.reloadAfterTransactionChange(language: AppLanguage.preferred([locale.identifier]))
                } else {
                    await holder.start()
                }
            }
            .task { await outbox.sendWaiting() }
            #if DEBUG
            .task { await startPhoneSample() }
            .task(id: store.dashboard == nil) {
                // `-sampleIncome` without a page: the income side of the month shown, which only a page shows in Numbers.
                guard sampleActive, layout.layout.start == .numbers, place.path.isEmpty, let month = store.currentMonth,
                      LaunchArguments.current.contains("-sampleIncome") else { return }
                place.path = [DashboardRoute(monthPage: month.key, side: .income)]
            }
            #endif
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    store.appLeft()
                    heldLink = nil
                }
                if phase == .active {
                    store.appReturned()
                    let generation = outbox.generation
                    Task {
                        await holder.retry()
                        await store.refreshOnForeground()
                        await outbox.sendWaiting(generation: generation)
                    }
                }
            }
            .task { store.setWidgetRedMode(theme.red) }
            .onChange(of: holder.state) { old, new in
                if old == .open, new != .open {
                    closeStoreScreens()
                }
                if new == .open { Task { await imports.storeOpened() } }
            }
            .onChange(of: lock.isOn) { _, on in
                if !on { store.republishWidget() }            // the lock kept no numbers for the widgets
            }
            .onChange(of: lock.isLocked) { _, locked in
                guard !locked, !heldFiles.isEmpty else { return }
                let files = heldFiles
                heldFiles = []
                receiveSharedFiles(files, generation: heldFilesGeneration)
            }
            .onOpenURL(perform: route)
            .overlay(alignment: .bottom) {
                ImportFeedback(store: imports, palette: palette, offer: reminderOffer, quickSort: quickSortOffer) {
                    showsGuide = true
                }
            }
            // Brief 204: files dropped on the main screen go the way a shared file goes; while they hover, the screen
            // says that letting go imports them (over the import's result too).
            .fileDrops(enabled: takesDrops, palette: palette, dropped: receiveDropped)
            .sheet(isPresented: $showsSettings, onDismiss: {
                if chooser?.origin == .settings { chooser = nil }       // it covered Settings as that closed
                importPickedInGuide()
            }) {
                SettingsScreen(app: SettingsApp(name: "Aresium",
                                                licences: [.shopList(), .localPlaces()] + BundledLicence.enginePackages()),
                               identity: .aresium, sample: sampleActive) {
                    if holder.phone != nil { PhoneSettingsSection(holder: holder, data: phoneData, palette: palette) }
                    // Brief 46: Local messages follow the data section and come before Lock.
                    if holder.phone != nil, let messages = store.messages {
                        MessagesSettingsSection(messages: messages, lock: lock)
                    }
                    LockSettingsSection(lock: lock)
                    // Last of Aresium's own, so it sits just above General → Appearance: how the app looks. Adding up
                    // names (brief 53) when the store is open.
                    DashboardSettingsSection(layout: layout.layout, chooseLayout: { openChooser(from: .settings) },
                                             sums: holder.phone != nil ? store.sums : nil)
                } help: {
                    NavigationLink {
                        BankGuideList(importing: guideImport { showsSettings = false }, outbox: outbox)
                    } label: {
                        SettingsRow(title: String(localized: "Get the file from your bank"))
                    }
                    .buttonStyle(SettingsRowStyle())
                    SettingsDivider()
                    Button {
                        showsSettings = false
                        startTour()
                    } label: {
                        SettingsRow(title: String(localized: "Tour of Aresium"),
                                    subtitle: String(localized: "With made-up sample data"), trailing: .none)
                    }
                    .buttonStyle(SettingsRowStyle())
                }
            }
            .background {
                LayoutChooserWindow(content: chooser.map { layoutChooser($0, in: geometry) }, locked: lock.isLocked)
            }
            .sheet(isPresented: $showsGuide, onDismiss: importPickedInGuide) {
                BankGuideSheet(importing: guideImport { showsGuide = false }, outbox: outbox)
            }
            .sheet(isPresented: Binding(get: { showsCategoryList }, set: { if !$0 { categoryListClosed() } })) {
                // After an import that added payments while no category is chosen (`ImportStore`), or from the
                // dashboard's card while none is (brief 215): ticking sorts the payments.
                if let phone = holder.phone {
                    NavigationStack {
                        CategoryPickerScreen(model: CategoryPickerModel(phone: phone) {
                            await store.reloadAfterTransactionChange()
                        }, afterImport: imports.asksForCategories, done: categoryListClosed)
                    }
                    .presentationBackground(Ink.background)
                }
            }
            .background {
                // Import data's file picker, on a view of its own (one file picker per view; the restore's is below).
                Color.clear
                    .fileImporter(isPresented: $picksFiles, allowedContentTypes: importTypes,
                                  allowsMultipleSelection: true) { result in
                        switch result {
                        case let .success(urls): if !urls.isEmpty { Task { await imports.receive(urls) } }
                        case let .failure(error): imports.show(error.localizedDescription, success: false)
                        }
                    }
            }
            .sheet(item: Binding(get: { imports.layoutRequest }, set: { _ in })) { request in
                // An unknown bank's file: "Does this look right?", then the column check.
                if let phone = holder.phone {
                    FileCheckSheet(model: FileCheckModel(request: request, phone: phone, imports: imports), palette: palette)
                }
            }
            .receiptCapture(receipts, palette: palette)
            .cashEntry($cashEntry, saved: cashEntrySaved)
            .sheet(item: Binding(get: { pendingReceiptQuestion }, set: { if $0 == nil { receiptQuestionClosed() } })) { question in
                // After a bank import: a waiting card receipt with payments to ask about, once each.
                if let phone = holder.phone {
                    ReceiptQuestionSheet(question: question, phone: phone, palette: palette) {
                        await store.reloadAfterTransactionChange()
                    }
                    .onAppear { askedReceipt = question.id }
                }
            }
            .fileImporter(isPresented: $restoringExport, allowedContentTypes: [.json]) { result in
                if case let .success(url) = result { Task { await phoneData.restore(from: url) } }
            }
            .overlay(alignment: .bottom) {
                // A restore from the first screen shows its problem there.
                if let problem = phoneData.problem, !showsSettings, mainScreen != .firstScreen {
                    Text(problem).font(AppFont.text(13)).foregroundStyle(palette.expenseText).padding(18)
                }
            }
        }
        .onChange(of: MessageTapRouter.shared.openedURL, initial: true) { _, _ in
            if let url = MessageTapRouter.shared.take() { route(url) }
        }
        .onChange(of: layout.layout) {
            place.showStart(in: store)
            startScroll.reset()
        }
        .onChange(of: tour != nil) { _, touring in store.messages?.setTour(touring) }
        // Brief 99: the quick sort opened from Not sorted's list answers its offer too; and an offer whose import left
        // nothing Not sorted (or it was sorted since) is over, so it never shows later without an import.
        .onChange(of: place.quickSort != nil) { _, open in if open { imports.quickSortOfferAnswered() } }
        .onChange(of: quickSortOfferExpired) { _, expired in if expired { imports.quickSortOfferAnswered() } }
        .onChange(of: holder.state) { _, _ in routeHeldLink() }
        .onChange(of: store.dashboard != nil) { _, _ in routeHeldLink() }
        .onChange(of: lock.isLocked) { _, _ in routeHeldLink() }
        .background { LockWindowReader(lockWindow: lockWindow) }
        .task { store.installMessages(lock: lock, active: messagesActive) }
        .task { handOverForgotCode() }
        // A tour the app was closed in left its made-up store behind: it goes now (no tour runs yet).
        .task { if tour == nil { TourWorld.removeLeftovers() } }
        .onChange(of: tour?.phase == .ended) { _, ended in
            if ended { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { tour = nil } }
        }
        #if DEBUG
        .task { await startDebugTour() }
        .task(id: store.dashboard == nil) {
            // `-openLayouts start|settings`: the chooser, over the start screen or over Settings.
            guard sampleActive, store.dashboard != nil, let origin = LaunchArguments.value("-openLayouts") else { return }
            try? await Task.sleep(for: .seconds(1))
            openChooser(from: origin == "settings" ? .settings : .start)
        }
        #endif
    }

    /// Bank formats supported by the bundled engine.
    private var importTypes: [UTType] { PhoneImportTypes.all }

    /// The guide's Choose file: the file picker for this mode; the files are imported once the guide's sheet has closed
    /// (`close`, then `importPickedInGuide`), so the import's own windows can show.
    private func guideImport(close: @escaping () -> Void) -> GuideImport {
        GuideImport(types: importTypes) { result in
            switch result {
            case let .success(urls): pickedInGuide = urls
            case let .failure(error): imports.show(error.localizedDescription, success: false)
            }
            close()
        }
    }

    private func importPickedInGuide() {
        guard !pickedInGuide.isEmpty else { return }
        let urls = pickedInGuide
        pickedInGuide = []
        Task { await imports.receive(urls) }
    }

    /// Widget links, notification taps and shared files all end the tour before opening the person's own store.
    private func route(_ url: URL) {
        tour?.end()
        if url.isFileURL {
            receiveFromOutside([url])
        } else if let destination = AresiumURL(url: url) {
            // Month links need the first dashboard. The file picker needs the open store and an unlocked window.
            if holder.state != .open || (destination == .importData ? lock.isLocked : store.dashboard == nil) {
                heldLink = url
                return
            }
            heldLink = nil
            closeChooser(withSettings: true)
            place.follow(destination, in: store)
            if destination == .importData, holder.phone != nil { importData() }
        }
    }

    /// The one way in for files from outside Aresium (the share sheet's and AirDrop's Inbox copies, a drop's copies):
    /// the import as for a shared file, which removes the copies once read; held while the lock is on, imported once it
    /// is unlocked.
    private func receiveFromOutside(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let generation = holder.storeGeneration.current
        if lock.isLocked {
            if heldFilesGeneration != generation {
                ImportFileReader.removeSharedCopies(heldFiles)
                heldFiles.removeAll()
                heldFilesGeneration = generation
            }
            heldFiles.append(contentsOf: urls)
        } else {
            receiveSharedFiles(urls, generation: generation)
        }
    }

    private func receiveSharedFiles(_ urls: [URL], generation: Int) {
        closeChooser(withSettings: true)
        Task {
            guard generation == holder.storeGeneration.current else {
                ImportFileReader.removeSharedCopies(urls)
                return
            }
            await imports.receive(urls, source: .shared)
        }
    }

    /// The copies of the files dropped on the main screen (brief 204). A drop the import took whose files could not be
    /// copied at all says so in the result's place.
    private func receiveDropped(_ copies: [URL], failed: Int) {
        if copies.isEmpty, failed > 0 {
            imports.show(String(localized: "The dropped file could not be read."), success: false)
        }
        receiveFromOutside(copies)
    }

    /// Whether the main screen takes dropped files now (`FileDrop.targetOn`).
    private var takesDrops: Bool {
        FileDrop.targetOn(screen: mainScreen, storeOpen: holder.phone != nil, locked: lock.isLocked)
    }

    private func routeHeldLink() {
        guard let url = heldLink else { return }
        route(url)
    }

    /// The tour, from the first screen or Settings → Help: fills its made-up store in place of the dashboard.
    private func startTour() {
        guard tour == nil else { return }
        let model = TourModel(layout: layout.layout)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { tour = model }
        Task { await model.start() }
    }

    /// The band in the tour: the word ends its screens as everywhere, but red mode is not part of the tour.
    private func tourBand(in geometry: GeometryProxy) -> AresiumBand {
        AresiumBand(palette: palette, width: geometry.size.width, hidden: theme.isAnimating) { _ in }
    }

    #if DEBUG
    /// Screenshots: `-tour <step>` starts the tour at that step (`TourStep`, 1–25; one its layout leaves out: at the next);
    /// `-tourSettings` opens its Settings.
    private func startDebugTour() async {
        guard sampleActive, tour == nil, let value = LaunchArguments.value("-tour"),
              let step = Int(value).flatMap(TourStep.init(rawValue:)) else { return }
        let model = TourModel(layout: layout.layout)
        tour = model
        await model.start(at: step)
        if LaunchArguments.current.contains("-tourSettings") { model.openSettings() }
    }
    #endif

    /// What shows in place of the dashboard: the tour, the store's state, the first screen when the store is empty or
    /// the dashboard.
    private var mainScreen: MainScreen {
        MainScreen.choose(tour: tour?.phase, storeShown: showsDashboard,
                          phoneRecords: holder.phone.map { $0.summary.payments + $0.summary.receipts })
    }

    /// Import data (the first screen): the file picker.
    private func importData() {
        picksFiles = true
    }

    /// The Import (the first screen's Import data, the dashboard's import button): Choose file, Scan receipt,
    /// Choose receipt photo or Add cash.
    private var phoneImportChoices: ImportChoices {
        ImportChoices(chooseFile: importData, scanReceipt: receipts.scan, choosePhoto: receipts.choosePhoto,
                      addCash: addCash)
    }

    /// Import → Add cash: the window for cash spent or received by hand.
    private func addCash() {
        guard let phone = holder.phone else { return }
        cashEntry = CashEntryModel(phone: phone)
    }

    /// Add cash saved: its line in the import's result banner, and the dashboard built again.
    private func cashEntrySaved(_ entry: LedgerReceipt) async {
        let line = entry.direction == .in ? String(localized: "Saved: cash received.") : String(localized: "Saved: cash spent.")
        imports.show(line, success: true)
        await store.reloadAfterTransactionChange()
    }

    /// The category list over the dashboard : after an import (`ImportStore.asksForCategories`), or from
    /// the card shown while no category is chosen (`DashboardPlace.choosesCategories`, brief 215); once no other sheet
    /// of the app is open (a file shared in while Settings or the guide is open waits for it to close).
    private var showsCategoryList: Bool {
        (imports.asksForCategories || place.choosesCategories) && holder.phone != nil && !showsSettings && !showsGuide
            && chooser == nil
    }

    /// The category list closed (Done, its question answered, or swiped away once something is ticked).
    private func categoryListClosed() {
        imports.categoriesClosed()
        place.choosesCategories = false
    }

    /// The after-import question to show now: once the import, its file check window and the category picker are done
    /// (the picker first when both are due), and no other window of the app is open.
    private var pendingReceiptQuestion: ReceiptQuestion? {
        guard let phone = holder.phone, !imports.isBusy, !imports.asksForCategories, imports.layoutRequest == nil,
              !showsSettings, !showsGuide, chooser == nil, receipts.reading == nil, cashEntry == nil, tour == nil
        else { return nil }
        return phone.receiptQuestions.first
    }

    /// The one-time offer of the messages (brief 46), in the import result's place: after the first import that added
    /// payments, once its result (with the send card), the category picker and any other window are done. Never in the
    /// tour, nor in the samples (their messages are none, or a pretend model that offers only with
    /// `-sampleReminderOffer`).
    private var reminderOffer: ReminderOfferChoice? {
        guard let messages = store.messages else { return nil }
        let moment = ReminderOffer.Moment(messages: messages, imports: imports, tour: tour != nil, locked: lock.isLocked,
                                          window: windowOpen, quickSort: quickSortOffer != nil || place.quickSort != nil)
        guard ReminderOffer.shows(moment) else { return nil }
        return ReminderOfferChoice(interval: messages.preferences.interval,
                                   turnOn: { acceptReminderOffer(messages) },
                                   notNow: { messages.declineReminderOffer() })
    }

    /// A window of the app the offers after an import wait for (an offer never shows on top of one).
    private var windowOpen: Bool {
        showsSettings || showsGuide || picksFiles || restoringExport || imports.layoutRequest != nil
            || pendingReceiptQuestion != nil || receipts.reading != nil || receipts.scanning || receipts.pickingPhoto
            || cashEntry != nil || place.choosesCategories || chooser != nil
    }

    /// The quick sort's offer after an import (brief 99), in the result's place before the messages' offer: "34 payments
    /// not sorted", Go through (the flow over the dashboard) and Later.
    private var quickSortOffer: QuickSortOfferChoice? {
        let moment = quickSortMoment
        guard holder.phone != nil, QuickSortOffer.shows(moment) else { return nil }
        return QuickSortOfferChoice(tally: moment.tally, goThrough: {
            imports.quickSortOfferAnswered()
            place.quickSort = QuickSortFlow(store: store)
        }, later: { imports.quickSortOfferAnswered() })
    }

    private var quickSortMoment: QuickSortOffer.Moment {
        QuickSortOffer.Moment(imports: imports, store: store, tour: tour != nil, locked: lock.isLocked,
                              window: windowOpen || place.quickSort != nil)
    }

    /// The import that set the offer left nothing Not sorted, or it was sorted since.
    private var quickSortOfferExpired: Bool {
        QuickSortOffer.expires(quickSortMoment, dashboardShown: store.dashboard != nil && holder.phone != nil)
    }

    /// The offer's Turn on: both messages on (iOS asks now, the first time); once iOS allowed them, a line in the
    /// result's place says where they are changed. Waiting for iOS's answer happens off the tap (`idle`).
    private func acceptReminderOffer(_ messages: AresiumMessages) {
        messages.acceptReminderOffer()
        Task {
            await messages.idle()
            // Never in place of a result that came meanwhile.
            if messages.authorization == .allowed, messages.preferences.enabled, imports.banner == nil, !imports.isBusy {
                imports.show(String(localized: "Messages are on. You can change them in Settings."), success: true)
            }
        }
    }

    /// The question was closed without an answer: that receipt waits (asked again only after the next import).
    private func receiptQuestionClosed() {
        guard let phone = holder.phone, let id = askedReceipt,
              let question = phone.receiptQuestions.first(where: { $0.id == id }) else { return }
        phone.dismissQuestion(question)
    }

    private var showsDashboard: Bool { store.isSample || holder.state == .open }

    private func closeStoreScreens() {
        place = DashboardPlace()
        cashEntry = nil
        askedReceipt = nil
        pickedInGuide = []
        showsGuide = false
        showsSettings = false
        chooser = nil
        picksFiles = false
        restoringExport = false
        heldLink = nil
        tour?.end()
    }

    private func handOverForgotCode() {
        let holder = holder, lock = lock
        lockWindow.forgot = { try await holder.deleteLocalDataAndReset(lock) }
    }

    #if DEBUG
    /// `-samplePhone` / `-samplePhoneEmpty`: the made-up phone store, then the screens the arguments ask for.
    private func startPhoneSample() async {
        guard samplePhone, holder.phone == nil else { return }
        let arguments = LaunchArguments.current
        do {
            let (phone, storage) = try await PhoneSample.backend(empty: arguments.contains("-samplePhoneEmpty"))
            // Kept receipts before the store shows, so the first dashboard (and a page opened at launch) has them.
            if arguments.contains("-sampleReceipts") { try await PhoneSample.addReceipts(phone) }
            if arguments.contains("-sampleCash") { try await PhoneSample.addCash(phone) }
            if arguments.contains("-sampleShopReceipt") { try await PhoneSample.addShopReceipt(phone) }
            if arguments.contains("-sampleImportQuestion") { try await PhoneSample.addImportQuestions(phone) }
            await holder.showFixed(phone, storage: storage)
            // Settings → Messages and the offer on the sample (brief 46): a pretend model; nothing reaches iOS.
            store.installSampleMessages()
            SettingsTiming.startIfRequested()
            // `-importData`: the first screen's Import data at launch (the file picker).
            if arguments.contains("-importData") { importData() }
            // `-choosePhoto`: Import → Choose receipt photo at launch (the photo picker). Receipts (the simulator has no camera):
            // the made-up receipt read through the real Vision path and the engine, as a scanned one.
            if arguments.contains("-choosePhoto") { receipts.choosePhoto() }
            // `-addCash spent|received` without `-openCash`: Import → Add cash at launch (`-openPaidFrom`: its Paid from).
            if !arguments.contains("-openCash"), let direction = LaunchArguments.value("-addCash") {
                cashEntry = CashEntryModel(direction: direction == "received" ? .in : .out, phone: phone)
            }
            await startReceiptSample(phone, arguments: arguments)
            // `-sampleImport`: the made-up bank file imported as if picked; on `-samplePhoneEmpty` (no category chosen)
            // the category picker opens after it, as after a real import (`-sampleTick`, `-samplePickerDone` in it).
            if arguments.contains("-sampleImport") { imports.debugImport([TourData.bankFile(now: .now)]) }
            if arguments.contains("-sampleLayout"), let file = PhoneSample.unknownBankFile() {
                imports.debugImport([file])           // the window; `-sampleReading 2|columns` in it
            }
            if arguments.contains("-sampleFormat") { await showSampleFormat(phone) }
            await startQuickSortSample(arguments)
            if arguments.contains("-sampleImportResult") {
                // An import's result line, as a bank file of 45 payments leaves it (made-up numbers).
                let result = PhoneImportResult(name: "Umsaetze-Girokonto.csv", added: 42, already: 3, sorted: 38, waiting: 4)
                imports.debugShowResult(ImportWording.summary([result]), files: [result.displayMessage])
            }
        } catch {
            holder.debugShow(.failed(error.localizedDescription))
        }
    }

    /// The quick sort in the phone sample (brief 99): `-sampleQuickSortOffer` offers it as after an import (on the
    /// dashboard once it shows); `-openQuickSort` opens it, `-quickSortSkip <n>` skips the first n cards,
    /// `-quickSortSort <category>` then sorts the card shown into it, `-quickSortFinish` skips the rest (the end).
    /// `-sampleQuickSort` (PhoneSample) adds made-up people to go through.
    private func startQuickSortSample(_ arguments: [String]) async {
        if arguments.contains("-sampleQuickSortOffer") { imports.debugOfferQuickSort() }
        guard arguments.contains("-openQuickSort") else { return }
        for _ in 0..<100 where store.dashboard == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(400))
        let flow = QuickSortFlow(store: store)
        place.quickSort = flow
        try? await Task.sleep(for: .milliseconds(700))
        for _ in 0..<(LaunchArguments.value("-quickSortSkip").flatMap(Int.init) ?? 0) { flow.skip() }
        if let name = LaunchArguments.value("-quickSortSort") {
            try? await Task.sleep(for: .milliseconds(500))
            await flow.card?.sort(name)
        }
        if arguments.contains("-quickSortFinish") {
            while flow.card != nil { flow.skip() }
        }
    }

    /// Receipts in the phone sample (`ReceiptSample`, `PhoneSample.addReceipts`): `-sampleReceipt` the check window read
    /// from the register's code (the made-up shop's name is not sure; `-sampleReceiptShop REWE` prints a chain the shop
    /// list knows, so everything is sure), `-sampleReceiptUnsure` with fields to check first (no code, no
    /// payment line, a damaged total), `-sampleReceiptBlank` nothing read; `-sampleReceiptQuestion` the receipt saved
    /// with two bank payments of its amount: "Is this the same payment?"; `-sampleReceipts` made-up receipts kept in
    /// the store (waiting, cash, joined, another currency), then `-sampleCategory … -samplePhoneTransaction <shop>`
    /// opens one (`-editReceipt`: its Edit at once), `-openSheet settings -openReceipts` Settings → Receipts.
    /// `-sampleShopCorrection <name>`: the made-up receipt's shop was corrected to this name before (brief 33), so
    /// `-sampleReceipt` shows it as "Corrected by you before".
    private func startReceiptSample(_ phone: PhoneBackend, arguments: [String]) async {
        if let name = LaunchArguments.value("-sampleShopCorrection"),
           let change = ShopNames.change(read: ReceiptSample.shop, saved: name) {
            try? await phone.ledger.apply(change)
        }
        if arguments.contains("-sampleReceiptQuestion") {
            try? await PhoneSample.addQuestionPayments(phone)
            receipts.read([ReceiptPage(image: ReceiptSample.image())])
            await receipts.finished()
            if case let .checking(check)? = receipts.reading?.phase {
                check.method = .card
                await receipts.save(check)
            }
        } else if arguments.contains("-sampleReceipt") {
            receipts.read([ReceiptPage(image: ReceiptSample.image(shop: LaunchArguments.value("-sampleReceiptShop")))])
        } else if arguments.contains("-sampleReceiptUnsure") {
            receipts.read([ReceiptPage(image: ReceiptSample.unsureImage())])
        } else if arguments.contains("-sampleReceiptBlank") {
            receipts.read([ReceiptPage(image: ReceiptSample.blankImage())])
        }
    }

    /// `-sampleFormat`: the made-up unknown bank's file, confirmed as the engine reads it first, imported for real: the
    /// result with the send card. `-formatBank <name>` types the name, `-formatPhase sending|sent|kept|refused|badName`
    /// shows a state (`-formatMessage <text>`: the server's refusal), `-openFormatDetails` opens "What is sent?",
    /// `-formatFocus` the keyboard on the name.
    private func showSampleFormat(_ phone: PhoneBackend) async {
        guard let file = PhoneSample.unknownBankFile(),
              let layout = try? await phone.engine.readings(file.data, layouts: []).first?.layout else { return }
        try? await phone.saveLayout(layout)
        imports.debugImport([file])
        for _ in 0..<50 where imports.banner?.share == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let card = imports.banner?.share else { return }
        if let bank = LaunchArguments.value("-formatBank") { card.bank = bank }
        switch LaunchArguments.value("-formatPhase") {
        case "sending": card.debugPhase(.sending)
        case "sent": card.debugPhase(.sent)
        case "kept": card.debugPhase(.kept)
        case "refused": card.debugPhase(.refused(LaunchArguments.value("-formatMessage") ?? BankFormatCard.refusedLine()))
        case "badName": card.debugProblem(LaunchArguments.value("-formatMessage") ?? BankFormatCard.refusedLine())
        default: break
        }
    }
    #endif

    /// The band that ends each screen's scroll content; tapping it enters or leaves the special mode.
    private func band(in geometry: GeometryProxy) -> AresiumBand {
        let screenHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
        return AresiumBand(palette: palette, width: geometry.size.width, hidden: theme.isAnimating) { wordFrame in
            guard !theme.isAnimating else { return }
            bandLanding = screenHeight - wordFrame.maxY
            theme.send(.band, reduceMotion: reduceMotion)
        }
    }

    @MainActor
    private func runTransition() async {
        guard let transition = theme.transition, pausedIntroProgress == nil else { return }
        let haptic = UIImpactFeedbackGenerator(style: .soft)
        haptic.prepare()
        let hero = transition.entering ? 0.26 : 0.30
        let clock = ContinuousClock()
        let start = clock.now
        do {
            try await clock.sleep(until: start.advanced(by: .seconds(IntroTimeline.duration * hero)))
            guard theme.transition?.id == transition.id else { return }
            haptic.impactOccurred()
            try await clock.sleep(until: start.advanced(by: .seconds(IntroTimeline.duration * IntroTimeline.swapAt)))
            theme.advance(to: IntroTimeline.swapAt)
            try await clock.sleep(until: start.advanced(by: .seconds(IntroTimeline.duration)))
            theme.advance(to: 1)
        } catch is CancellationError {
            // A changed Reduce Motion preference finishes the transition and cancels this clock.
        } catch {
            theme.finishImmediately()
        }
    }

    /// The start screen's Import menu. The bundled sample shows the unavailable action.
    private var dashboardImport: ScreenHeader.Import {
        ScreenHeader.Import(store: imports, choices: holder.phone == nil ? nil : phoneImportChoices)
    }

    /// The tour's import button: every item only answers its step (`ImportChoices.tour`).
    private func tourImport(_ tour: TourModel) -> ScreenHeader.Import? {
        guard let world = tour.world else { return nil }
        return ScreenHeader.Import(store: world.imports, choices: .tour { tour.importTapped() })
    }

    /// The tour's search (brief 77): the page on the tour's own stack, searching its made-up store.
    private func tourSearch(_ tour: TourModel) -> (() -> Void)? {
        guard tour.world?.dashboard.offersSearch == true else { return nil }
        return {
            var place = tour.place
            place.open(.search)
            tour.update(place)
        }
    }

    /// A screen's header; the tour's screens name its store (`in`) and open its own Settings. `imports`: the start
    /// screen's import button; `search`: its search .
    private func header(_ route: DashboardRoute? = nil, in dashboard: DashboardStore? = nil,
                        imports: ScreenHeader.Import? = nil, search: (() -> Void)? = nil, dropPoint: Bool = false,
                        chooseLayout: (() -> Void)? = nil, openSettings: (() -> Void)? = nil) -> some View {
        let store = dashboard ?? store
        let category = route.flatMap {
            $0.cash || $0.monthPage != nil || $0.overview || $0.fixedCosts ? nil : store.category($0.category, side: $0.side)
        }
        let subtitle: String? = route.flatMap { route -> String? in
            if route.search { return nil }                                                   // the search (brief 77)
            if route.fixedCosts { return nil }                                   // the fixed costs page (brief 209)
            // A month's page (brief 56), Overview's (brief 390).
            if route.monthPage != nil || route.overview { return String(localized: "Expenses and income") }
            // A name's page (brief 44); its months' pages (brief 55) read as a category's month list, below.
            if route.name != nil && route.month == nil { return String(localized: "All payments") }
            // The Cash page: its month, or its months (Overview).
            if route.cash { return route.month.map { store.monthTitle($0) } ?? String(localized: "By month") }
            if let key = route.month {
                let month = store.dashboard?.months.first { $0.key == key }?.title() ?? key
                return String(localized: "\(month) · payments")
            }
            return route.side == .income ? String(localized: "Monthly income") : String(localized: "Monthly spend")
        }
        let title = route.map { route in
            if route.search { return String(localized: "Search") }
            if route.fixedCosts { return FixedCostWords.title(route.side) }
            if let month = route.monthPage { return store.monthTitle(month) }
            if route.overview { return String(localized: "Overview") }
            return route.name?.title ?? (route.cash ? String(localized: "Cash") : CategoryName.shown(route.category))
        } ?? "Aresium"
        return ScreenHeader(title: title, subtitle: subtitle,
                            category: category, palette: palette,
                            back: route == nil ? nil : { back(route) },
                            select: route.flatMap { selectIcon($0, in: store) },
                            sums: route.flatMap { sumsIcon($0, in: store) },
                            search: search,
                            imports: imports,
                            dropPoint: dropPoint,
                            chooseLayout: chooseLayout,
                            leaveRed: {
            guard !theme.isAnimating, theme.red else { return }
            bandLanding = nil
            theme.send(.header, reduceMotion: reduceMotion)           // the X: back to light or dark
        }, openSettings: openSettings ?? { showsSettings = true })
    }

    // MARK: the chooser of the layouts (brief 390)

    /// Over the start screen while it shows the person's months and nothing else is going on there.
    private var offersChooser: Bool {
        mainScreen == .dashboard && store.currentMonth != nil && !theme.isAnimating && !imports.isBusy
    }

    private func openChooser(from origin: LayoutChooser.Origin) {
        guard chooser == nil, origin == .settings || (offersChooser && !windowOpen && place.path.isEmpty) else { return }
        // The answer to the hold, at once: the cards take a moment to be drawn before the screen shrinks.
        if origin == .start { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        chooser = LayoutChooser(origin: origin, inUse: layout.layout, hasStart: mainScreen == .dashboard)
    }

    /// The chooser goes at once: what was under it is what its last card shows. With Settings too, when it was opened from
    /// there: after a layout was put in use, and when a link, a message or a shared file leads to the dashboard. Settings
    /// closes first then, under it.
    private func closeChooser(withSettings: Bool) {
        guard let open = chooser else { return }
        guard withSettings, open.origin == .settings, showsSettings else { return chooser = nil }
        var quiet = SwiftUI.Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { showsSettings = false }
    }

    private func layoutChooser(_ chooser: LayoutChooser, in geometry: GeometryProxy) -> some View {
        LayoutChooserScreen(chooser: chooser, palette: palette, use: { layout.use($0) },
                            close: {
            closeChooser(withSettings: chooser.hasStart && layout.layout != chooser.inUse)
        }) { shown in
            // The start screen as `DashboardStack` shows it: as it stands in the layout in use, as it opens in the others.
            let inUse = shown == chooser.inUse
            VStack(spacing: 0) {
                header(imports: dashboardImport, search: store.offersSearch ? {} : nil)
                StartScreen(store: store, palette: palette, current: .constant(!inUse || place.current),
                            side: .constant(inUse ? place.side : .expenses), layout: shown, graphMoves: graphMoves,
                            band: band(in: geometry), asItOpens: !inUse, rest: .picture(inUse ? startScroll : nil, in: chooser),
                            openGuide: {}, openDay: { _ in }, openCategories: {}) { _ in }
            }
            .background { Wall(palette: palette) }
        }
        .id(ObjectIdentifier(chooser))
    }

    /// A category's payments in a month (brief 53): the icon of adding up, while some name has more payments there
    /// for a category’s payments. A tap adds up every name in the category, or none.
    private func sumsIcon(_ route: DashboardRoute, in store: DashboardStore) -> ScreenHeader.Sums? {
        guard store.offersSums, route.month != nil, !route.cash, route.name == nil else { return nil }
        let list = store.paymentList(route)
        guard list.canSum else { return nil }
        let category = store.sumCategoryKey(route.category)
        // On while the list shows every name with two or more payments as one row (fix 58); the tap reads the list
        // again, in case the dashboard changed since the header was drawn.
        return ScreenHeader.Sums(on: list.allSummed) {
            let names = store.paymentList(route).sumKeys
            withAnimation(SumMotion.animation(reduceMotion: reduceMotion)) { store.sums.toggleCategory(category, names: names) }
        }
    }

    /// A category's month list (brief 82): the select icon, while selecting is offered there (a row to
    /// select). Its tap turns the list into selection, the rows sliding in selecting's own motion (brief 200).
    private func selectIcon(_ route: DashboardRoute, in store: DashboardStore) -> (() -> Void)? {
        guard store.offersSelection(on: route) else { return nil }
        return {
            withAnimation(SelectionMotion.animation(reduceMotion: reduceMotion)) {
                if let tour {
                    var place = tour.place
                    place.selection = PaymentSelection(route: route)
                    tour.update(place)
                } else {
                    place.selection = PaymentSelection(route: route)
                }
            }
        }
    }

    /// The header's back button: the tour's dashboard or the person's, whichever shows.
    private func back(_ route: DashboardRoute?) {
        if let tour {
            var place = tour.place
            if !place.path.isEmpty { place.path.removeLast() }
            tour.update(place)
        } else if !place.path.isEmpty {
            place.path.removeLast()
        }
    }
}

#if DEBUG
#Preview { ContentView(lockWindow: LockWindow(lock: .forLaunch(arguments: ["-sampleData"])), arguments: ["-sampleData"]) }
#endif
