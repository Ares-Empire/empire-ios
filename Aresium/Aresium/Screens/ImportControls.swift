import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// What Import offers (brief 31): the bank file as before, a receipt scanned with Apple's document
/// scanner (only where VisionKit says its camera is supported; the iOS 27 simulator says yes but cannot record, so its
/// scanner stops at once: "The scanner stopped. Try again.", seen 2026-10-27) or a receipt's photo.
struct ImportChoices {
    let chooseFile: () -> Void
    let scanReceipt: (() -> Void)?
    let choosePhoto: () -> Void
    /// Cash spent or received by hand (brief 33).
    let addCash: () -> Void
    let paymentsToCheck: Int
    let review: (() -> Void)?

    init(chooseFile: @escaping () -> Void, scanReceipt: @escaping () -> Void, choosePhoto: @escaping () -> Void,
         addCash: @escaping () -> Void, paymentsToCheck: Int = 0, review: (() -> Void)? = nil) {
        self.chooseFile = chooseFile
        self.scanReceipt = VNDocumentCameraViewController.isSupported ? scanReceipt : nil
        self.choosePhoto = choosePhoto
        self.addCash = addCash
        self.paymentsToCheck = paymentsToCheck
        self.review = review
    }

    /// The tour: every choice only answers its import step; nothing is picked, scanned, read or entered.
    static func tour(_ answer: @escaping () -> Void) -> ImportChoices {
        ImportChoices(chooseFile: answer, scanReceipt: answer, choosePhoto: answer, addCash: answer)
    }
}

/// Import as Apple's usual menu: Choose file, Scan receipt, Choose receipt photo, Add cash, opened from `label` (the first
/// screen's main button, the dashboard's import button).
struct ImportMenu<Label: View>: View {
    let choices: ImportChoices
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            Button("Choose file", systemImage: "doc", action: choices.chooseFile)
            if let scan = choices.scanReceipt {
                Button("Scan receipt", systemImage: "doc.viewfinder", action: scan)
            }
            Button("Choose receipt photo", systemImage: "photo", action: choices.choosePhoto)
            Button("Add cash", systemImage: "banknote", action: choices.addCash)
            // Open checks after an import (brief 396): a group of its own under the ways to import.
            if let review = choices.review, choices.paymentsToCheck > 0 {
                Section {
                    Button(ImportPresentation.openChecks(choices.paymentsToCheck), systemImage: "doc.on.doc", action: review)
                }
            }
        } label: {
            label()
        }
        .menuStyle(.button)
    }
}

struct ImportButton: View {
    let store: ImportStore
    let palette: Palette
    /// Import's menu choices. The bundled sample has only the unavailable action.
    var choices: ImportChoices? = nil

    var body: some View {
        Group {
            if let choices {
                ImportMenu(choices: choices) { icon }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.isBusy ? Text("Importing bank files") : Text("Import"))
            } else {
                Button { store.showSampleUnavailable() } label: { icon }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Import bank files")
            }
        }
        .disabled(store.isBusy)
    }

    /// The header's look (brief 56: on the wall beside the gear, no box): the symbol, or the spinner while it imports.
    private var icon: some View {
        Group {
            if store.isBusy { ProgressView().tint(palette.secondary) }
            // The tray with the arrow in, as the drop overlay's (brief 215: the arrow out read as share or export).
            else { Image(systemName: "tray.and.arrow.down") }
        }
        .headerButtonFace()
        .foregroundStyle(palette.secondary)
    }
}

struct ImportFeedback: View {
    let store: ImportStore
    let palette: Palette
    /// The messages' offer after the first import (brief 46), in the result's place once the result has gone; nil while
    /// it does not show (`ReminderOffer.shows`).
    var offer: ReminderOfferChoice? = nil
    /// The quick sort's offer after an import (brief 99), first in that place; nil while it does not show
    /// (`QuickSortOffer.shows`).
    var quickSort: QuickSortOfferChoice? = nil
    let openGuide: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            // One toast per result: a new result starts unmoved (`BottomToast`'s swipe).
            if let banner = store.banner {
                ImportToast(banner: banner, store: store, palette: palette, openGuide: openGuide).id(banner.id)
            } else if let quickSort {
                // Later, also as a swipe down.
                BottomToast(palette: palette, closesBySwipe: { true }, close: quickSort.later) {
                    QuickSortOfferCard(offer: quickSort, palette: palette)
                }
                .id("quick-sort-offer")
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            } else if let offer {
                // Not now, also as a swipe down, as the send card's.
                BottomToast(palette: palette, closesBySwipe: { true }, close: offer.notNow) {
                    ReminderOfferCard(offer: offer, palette: palette)
                }
                .id("reminder-offer")
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        // An offer comes by itself after the result: it rises into place rather than appearing at once.
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.35), value: shownOffer)
    }

    /// Which offer shows: none, the messages' or the quick sort's.
    private var shownOffer: Int { quickSort != nil ? 2 : offer != nil ? 1 : 0 }
}

private struct ImportToast: View {
    let banner: ImportBanner
    let store: ImportStore
    let palette: Palette
    let openGuide: () -> Void
    @Environment(\.locale) private var locale

    private var asking: Bool {
        guard let share = banner.share else { return false }
        return share.shown == .asking || share.shown == .sending
    }

    var body: some View {
        // Swipe down to put it away, as a notification (brief 41); only where Dismiss (or Not now) would. A newer result
        // is never closed by this one's swipe.
        BottomToast(palette: palette, closesBySwipe: { store.closesBySwipe }, close: { [id = banner.id] in
            if store.banner?.id == id { store.close() }
        }) {
            content
        }
    }

    private var content: some View {
        let language = AppLanguage.preferred([locale.identifier])
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: banner.success ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(banner.success ? palette.income : palette.expenseText)
                Text(banner.message(language: language)).font(AppFont.text(13, weight: .semibold))
                    .foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            // Bookings the file had but couldn't be read (brief 426e): a line of its own under the summary, in the
            // failure's tone and not bold (brief 426d).
            if let unread = banner.unread(language: language) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(verbatim: unread).fixedSize(horizontal: false, vertical: true)
                }
                .font(AppFont.text(12.5, weight: .medium)).foregroundStyle(palette.expenseText)
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(banner.files(language: language).enumerated()), id: \.offset) { _, result in
                Text(result).font(AppFont.text(12)).foregroundStyle(palette.secondary)
            }
            // Open checks after an import (brief 396): a line of the result, as its first line (symbol, words), that
            // leads to the check; set apart by the result's thin line, as the bank card's offer is.
            if !banner.results.isEmpty, store.paymentsToCheck > 0 {
                Rectangle().fill(palette.line).frame(height: 1).padding(.vertical, 2)
                Button(action: store.reviewPayments) {
                    HStack(spacing: 9) {
                        Image(systemName: "doc.on.doc").foregroundStyle(palette.secondary).accessibilityHidden(true)
                        Text(verbatim: ImportPresentation.openChecks(store.paymentsToCheck, language: language))
                            .font(AppFont.text(13, weight: .semibold)).foregroundStyle(palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.muted).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !banner.pdfNames.isEmpty {
                if !banner.isPDFOnly {
                    Text(ImportBanner.pdfNotice(language: language)).font(AppFont.text(12))
                        .foregroundStyle(palette.secondary)
                }
                ForEach(Array(banner.pdfNames.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name).font(AppFont.text(12)).foregroundStyle(palette.secondary)
                }
                Button(action: openGuide) {
                    Text("How do I get my file?").minimumTapArea()
                }
                .font(AppFont.text(13, weight: .bold)).tint(palette.ink)
            }
            if let share = banner.share {
                // An unknown bank's file just read with the confirmed layout: the offer to send its format.
                Rectangle().fill(palette.line).frame(height: 1).padding(.vertical, 2)
                BankFormatCardView(card: share, palette: palette) { store.close() }
            }
            // While the card asks, its Not now closes the result.
            // The words stay as drawn; each takes taps over 44 pt (brief 41).
            if !asking {
                HStack(spacing: 24) {
                    if store.canRetry {
                        Button { Task { await store.importPendingFiles() } } label: { Text("Retry").minimumTapArea() }
                        Button { store.discard() } label: { Text("Discard").minimumTapArea() }
                    } else {
                        // Close / Schließen (brief 215): it only closes the notice; "Dismiss" shared Arestemis's
                        // "Entfernen", which read as removing the payments just imported.
                        Button { store.close() } label: {
                            Text("Close", comment: "The import result's button: closes the notice, nothing else.")
                                .minimumTapArea()
                        }
                    }
                }.font(AppFont.text(13, weight: .bold)).tint(palette.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The card at the bottom of the app (the website's `.import-toast`): the import's result, and the messages' offer in
/// its place (brief 46). The second card colour over a blur, so the list under it never shows through the words, and a
/// soft shadow; never taller than its content, and it scrolls when the screen is shorter. A swipe down puts it away as
/// a notification (brief 41) while `closesBySwipe` allows it and it does not scroll (there the drag belongs to the
/// scrolling); VoiceOver's escape does the same.
struct BottomToast<Content: View>: View {
    let palette: Palette
    /// Whether a swipe may close it now (read as the swipe ends, so a state that changed meanwhile counts).
    let closesBySwipe: () -> Bool
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The content's own height: the card is never taller, and scrolls when the screen is shorter.
    @State private var height: CGFloat = 0
    /// The height it is shown at (less than `height` when it scrolls).
    @State private var shownHeight: CGFloat = 0
    /// How far the finger has moved it; back to 0 by itself when the drag ends or is cancelled.
    @GestureState private var dragging: CGFloat = 0
    /// Where it is after the finger let go: sliding off, or back into place.
    #if DEBUG
    /// Screenshots: `-sampleBannerDrag <points>` shows it moved down as a swipe moves it.
    @State private var released = CGFloat(Double(LaunchArguments.value("-sampleBannerDrag") ?? "") ?? 0)
    #else
    @State private var released: CGFloat = 0
    #endif

    var body: some View {
        ScrollView {
            content()
                .padding(14)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(maxHeight: height)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 14).fill(palette.card2)
            }
            .shadow(color: Ink.shadow, radius: 20, y: 12)
        }
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line))
        .padding(.horizontal, 18).padding(.bottom, 14)
        .offset(y: dragging + released)
        .gesture(swipeAway, isEnabled: closesBySwipe() && height <= shownHeight + 1)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityAction(.escape) { if closesBySwipe() { close() } }
    }

    /// The swipe: the card follows the finger down (upwards only a little, as a sheet does); let go far or fast enough
    /// it slides off and closes, else it goes back. With Reduce Motion it closes without sliding off.
    private var swipeAway: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragging) { value, state, _ in state = Self.follow(value.translation.height) }
            .onEnded { value in
                // The finger's offset ends here (`dragging` is 0 again); `released` takes over from where it is.
                released = Self.follow(value.translation.height)
                let closes = value.translation.height > 44 || value.predictedEndTranslation.height > 140
                guard closes, closesBySwipe() else {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { released = 0 }
                    return
                }
                if reduceMotion {
                    close()
                    return
                }
                withAnimation(.easeOut(duration: 0.2)) {
                    released = shownHeight + 60          // below the screen's edge, shadow and all
                } completion: {
                    close()
                }
            }
    }

    /// Down follows the finger; up gives only a little.
    private static func follow(_ translation: CGFloat) -> CGFloat { translation > 0 ? translation : translation / 6 }
}

/// The offer's state and answers, from the owner of the messages (ContentView).
struct ReminderOfferChoice {
    /// How often the reminder would come (the line names it).
    let interval: MessageInterval
    let turnOn: () -> Void
    let notNow: () -> Void
}

/// The one-time offer after the first import (brief 46), in the result's card and place: the question, the line on the
/// reminder and the month review, Turn on and Not now, laid out as the send card's ("Help Aresium learn your bank").
struct ReminderOfferCard: View {
    let offer: ReminderOfferChoice
    let palette: Palette

    var body: some View {
        OfferCard(symbol: "bell", title: String(localized: "Remind you to import your bank's new file?"),
                  line: MessageWording.offerLine(offer.interval), main: Text("Turn on"), quiet: Text("Not now"),
                  palette: palette, act: offer.turnOn, decline: offer.notNow)
    }
}

/// An offer in the import result's card and place (the messages', brief 46; the quick sort's, brief 99): a quiet
/// symbol, the question, one line under it, then the main button and a quiet word that declines (taking taps over
/// 44 pt, brief 41), side by side or one under the other when they do not fit.
struct OfferCard: View {
    let symbol: String
    let title: String
    let line: String
    let main: Text
    let quiet: Text
    let palette: Palette
    let act: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: symbol).foregroundStyle(palette.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(AppFont.text(14.5, weight: .semibold))
                        .foregroundStyle(palette.ink).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: line).font(AppFont.text(12.5))
                        .foregroundStyle(palette.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    mainButton.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    quietButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    mainButton
                    quietButton
                }
            }
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var mainButton: some View {
        Button(action: act) { main }
            .buttonStyle(FormButtonStyle(accent: nil))
    }

    /// A quiet word, taking taps over 44 pt (brief 41), as the send card's Not now.
    private var quietButton: some View {
        Button(action: decline) { quiet.minimumTapArea() }
            .buttonStyle(.plain)
            .font(AppFont.text(13, weight: .bold)).foregroundStyle(palette.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}
