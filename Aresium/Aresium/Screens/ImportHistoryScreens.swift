import SwiftUI

// Settings → Imports and what leads from it (brief 396; the look, brief 396b): the list of imports in Settings' card, an
// import's page in the receipt page's look (title, labelled lines, the destructive button at the end), the deletion's
// confirmation as a short list, and the check after an import in the receipt question's look (sections of cards, the
// main answer at the end, Later in the bar). The words are `ImportPresentation`'s; the work is the models'.

struct ImportHistoryScreen: View {
    let phone: PhoneBackend
    let changed: () async -> Void
    @State private var entries: [ImportListEntry]?
    @State private var problem: String?
    @State private var malformedCount = 0
    @State private var malformedBalanceData = false
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            if malformedCount > 0 {
                FormProblem(text: String(localized: "Import membership is damaged for \(malformedCount) payments. They are outside the numbers."))
            }
            if malformedBalanceData {
                FormProblem(text: String(localized: "Aresium could not open your data") + " · "
                    + String(localized: "Balance after booking"))
            }
            if let entries {
                if entries.isEmpty {
                    FormNote(text: String(localized: "No imports yet."))
                } else {
                    let language = AppLanguage.preferred([locale.identifier])
                    let names = ImportNames(entries.map(\.record))
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SettingsDivider() }
                            NavigationLink {
                                ImportDetailScreen(model: ImportDetailModel(phone: phone, entry: entry, names: names),
                                                   changed: changed)
                            } label: {
                                ImportRow(entry: entry, names: names, language: language)
                            }
                            .buttonStyle(SettingsRowStyle())
                        }
                    }
                    .glassCard()
                }
            } else if let problem {
                FormProblem(text: problem)
            } else {
                ProgressView().tint(Ink.secondary)
            }
        }
        .contentMargins(18)
        .background { Ink.background.ignoresSafeArea() }
        .navigationTitle("Imports")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: phone.summary) { await load() }
        .onChange(of: phone.importEdit) { Task { await load() } }
    }

    private func load() async {
        do {
            let history = try await phone.ledger.importHistory()
            entries = history.entries
            malformedCount = history.malformedCount
            malformedBalanceData = history.malformedBalanceData
        }
        catch { problem = error.ledgerFailureMessage }
    }
}

/// One import in the list: the import day leads, followed by the file, account and bookings' days, and counts.
/// Open checks are marked by a dot.
private struct ImportRow: View {
    let entry: ImportListEntry
    let names: ImportNames
    let language: AppLanguage

    var body: some View {
        let record = entry.record
        let place = ImportPresentation.place(entry, language: language)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: names.title(record, language: language))
                    .font(AppFont.text(15, weight: .semibold)).foregroundStyle(Ink.primary)
                    .padding(.bottom, 1)
                if let file = record.fileName, !record.earlier { Text(verbatim: file) }
                if !place.isEmpty { Text(verbatim: place).foregroundStyle(Ink.secondary) }
                if !record.earlier {
                    Text(verbatim: ImportPresentation.counts(record, language: language))
                }
                if record.isLeftOut { Text("Left out") }
                if entry.openMarks > 0 {
                    OpenChecksLine(count: entry.openMarks, language: language).padding(.top, 3)
                }
            }
            .font(AppFont.text(12.5))
            .foregroundStyle(Ink.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// An import's open checks at a glance: a dot in the status red and "1 payment to check".
private struct OpenChecksLine: View {
    let count: Int
    let language: AppLanguage
    @ScaledMetric(relativeTo: .caption) private var dot: CGFloat = 7

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(StatusTone.issueColor).frame(width: dot, height: dot).accessibilityHidden(true)
            Text(verbatim: ImportPresentation.openChecks(count, language: language))
                .font(AppFont.text(12.5, weight: .semibold)).foregroundStyle(Ink.primary)
        }
    }
}

/// Labelled lines as the payment and receipt pages draw them: the label small and muted beside its value, a thin line
/// between; at the accessibility text sizes the label stands above its value.
private struct FactLines: View {
    struct Line {
        let label: String
        let value: String
        /// A value that only repeats what the other side says: the secondary ink.
        var quiet = false
        /// A value that differs from the other side: semibold.
        var strong = false
    }

    let lines: [Line]
    /// A line under the last one too (a page's lines); otherwise only between them (inside a card).
    var closed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    VStack(alignment: .leading, spacing: 5) {
                        label(line)
                        value(line)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    if closed || index < lines.count - 1 { divider }
                }
            }
        } else {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    GridRow {
                        label(line).fixedSize().padding(.vertical, 10).accessibilityHidden(true)
                        value(line).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                            .accessibilityLabel(Text(verbatim: "\(line.label), \(line.value)"))
                    }
                    if closed || index < lines.count - 1 { divider.gridCellUnsizedAxes(.horizontal) }
                }
            }
        }
    }

    private func label(_ line: Line) -> some View {
        Text(verbatim: line.label).font(AppFont.text(12, weight: .semibold)).foregroundStyle(Ink.muted)
    }

    private func value(_ line: Line) -> some View {
        Text(verbatim: line.value).font(AppFont.text(13.5, weight: line.strong ? .semibold : .regular))
            .foregroundStyle(line.quiet ? Ink.secondary : Ink.primary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var divider: some View { Rectangle().fill(Ink.line).frame(height: 1) }
}

private struct ImportDetailScreen: View {
    @State var model: ImportDetailModel
    let changed: () async -> Void
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private var language: AppLanguage { AppLanguage.preferred([locale.identifier]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let entry = model.entry { page(entry) }
                else if model.problem == nil { ProgressView().tint(Ink.secondary).frame(maxWidth: .infinity).padding(30) }
                if let problem = model.problem { FormProblem(text: problem).padding(.top, 14) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .background { Ink.background.ignoresSafeArea() }
        .navigationTitle("Import details")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.phone.summary) { await model.load() }
        .onChange(of: model.phone.importEdit) { Task { await model.load() } }
        .sheet(isPresented: $confirming, onDismiss: model.cancel) {
            confirmation
        }
    }

    /// The receipt page's order: the title and when, the labelled lines, the open checks, Delete at the end.
    @ViewBuilder private func page(_ entry: ImportListEntry) -> some View {
        let record = entry.record
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: model.names.title(record, language: language))
                .font(AppFont.text(22, weight: .bold)).foregroundStyle(Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !record.earlier {
                VStack(alignment: .leading, spacing: 3) {
                    if let file = record.fileName { Text(verbatim: file) }
                    Text(verbatim: ImportPresentation.imported(record, language: language))
                }
                .font(AppFont.text(13.5)).foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 20)
        FactLines(lines: ImportPresentation.facts(entry, language: language).map { FactLines.Line(label: $0.label, value: $0.value) },
                  closed: true)
        FormNote(text: ImportPresentation.transition(entry, language: language)).padding(.top, 16)
        Button {
            Task { if await model.toggleInclusion() { await changed() } }
        } label: {
            if record.isLeftOut { Text("Take back in") } else { Text("Leave out") }
        }
        .buttonStyle(FormButtonStyle(accent: nil))
        .disabled(model.working)
        .padding(.top, 12)
        if entry.openMarks > 0 {
            NavigationLink {
                ImportReviewScreen(model: ImportReviewModel(phone: model.phone, importID: entry.id)) {
                    await model.load()
                    await changed()
                }
            } label: {
                SettingsRow(title: ImportPresentation.openChecks(entry.openMarks, language: language),
                            subtitle: ImportPresentation.checkLine(language: language))
            }
            .buttonStyle(SettingsRowStyle()).glassCard()
            .padding(.top, 24)
        }
        Button(role: .destructive) {
            Task {
                await model.prepare()
                confirming = model.plan != nil
            }
        } label: {
            BusyLabel(text: Text("Delete import…"), busy: model.working && !confirming, tint: FormButtonStyle.dangerInk)
                .foregroundStyle(FormButtonStyle.dangerInk)
        }
        .buttonStyle(FormButtonStyle(kind: .destructive, accent: nil, busy: model.working && !confirming))
        .whileWorking(model.working, tapped: !confirming)
        .padding(.top, 28)
    }

    /// The live plan: what is deleted as the headline, the plan's other lines as a short list in a card, the warning for
    /// "Earlier imports", the note about the files; Delete (destructive) at the end, Cancel in the bar.
    private var confirmation: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.changedPlan {
                        FormProblem(text: String(localized: "The data changed. Review the updated deletion.")).padding(.bottom, 14)
                    }
                    if let plan = model.plan {
                        let words = ImportPresentation.deletion(plan, earlier: model.entry?.record.earlier == true,
                                                                language: language)
                        Text(verbatim: words.headline).font(AppFont.text(20, weight: .bold)).foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                        if let warning = words.warning {
                            Label { Text(verbatim: warning) } icon: { Image(systemName: "exclamationmark.triangle") }
                                .font(AppFont.text(14, weight: .semibold)).foregroundStyle(FormButtonStyle.dangerInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 4).padding(.top, 10)
                        }
                        if !words.items.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(words.items.enumerated()), id: \.offset) { index, item in
                                    if index > 0 { SettingsDivider() }
                                    Text(verbatim: item).font(AppFont.text(14)).foregroundStyle(Ink.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                        .padding(.horizontal, 16).padding(.vertical, 4)
                                }
                            }
                            .glassCard()
                            .padding(.top, 18)
                        }
                        if let note = words.note { FormNote(text: note).padding(.top, 12) }
                        Button(role: .destructive) {
                            Task {
                                if await model.delete() {
                                    confirming = false
                                    await changed()
                                    dismiss()
                                }
                            }
                        } label: {
                            BusyLabel(text: Text("Delete import"), busy: model.working, tint: FormButtonStyle.dangerInk)
                                .foregroundStyle(FormButtonStyle.dangerInk)
                        }
                        .buttonStyle(FormButtonStyle(kind: .destructive, accent: nil, busy: model.working))
                        .whileWorking(model.working, tapped: true)
                        .padding(.top, 24)
                    } else if model.working {
                        ProgressView().tint(Ink.secondary).frame(maxWidth: .infinity).padding(30)
                    }
                    if let problem = model.problem { FormProblem(text: problem).padding(.top, 14) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .background { Ink.background.ignoresSafeArea() }
            .navigationTitle("Delete import?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { confirming = false }.tint(Ink.primary).disabled(model.working)
                }
            }
        }
        .interactiveDismissDisabled(model.working)
    }
}

/// "Is this a payment you already have?" (brief 396, section 2b), in the receipt question's look: "1 of 3", the question
/// and its line, the new payment's card ("In this file") over a card for every stored payment it may be ("In Aresium"),
/// each with "Same payment, remove the copy" at its foot; "Different payments, keep both" is the main answer at the end,
/// Later in the bar. The cards stand one above the other at every text size, so neither is squeezed.
struct ImportReviewScreen: View {
    @State var model: ImportReviewModel
    let changed: () async -> Void

    /// The answer being saved: a candidate's id (remove the copy), or `.some(nil)` (keep both).
    @State private var answering: String??
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private var language: AppLanguage { AppLanguage.preferred([locale.identifier]) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let marks = model.marks, let mark = marks.first {
                    question(mark, position: model.answered + 1, of: model.answered + marks.count)
                } else if model.marks != nil {
                    FormNote(text: String(localized: "No payments to check.")).padding(.top, 16)
                } else if model.problem == nil {
                    ProgressView().tint(Ink.secondary).frame(maxWidth: .infinity).padding(30)
                }
                if let problem = model.problem { FormProblem(text: problem).padding(.top, 14) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background { Ink.background.ignoresSafeArea() }
        .navigationTitle("Check payments")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Later") { dismiss() }.tint(Ink.primary).disabled(model.working)
            }
        }
        .task(id: model.phone.summary.paymentsToCheck) { await model.load() }
        .onChange(of: model.phone.importEdit) { Task { await model.load() } }
        .alert("Same payment, remove this copy?",
               isPresented: Binding(get: { model.merge != nil }, set: { if !$0 { model.cancelMerge() } }),
               presenting: model.merge) { plan in
            Button("Remove copy", role: .destructive) {
                answer(plan.copyID, keeping: plan.candidateID, plan: plan)
            }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            let list = model.phone.catalog.map { PhoneCategoryList(catalog: $0, chosen: model.phone.summary.chosen,
                                                                     language: language) }
            Text(verbatim: ImportPresentation.merge(plan, list: list, language: language).joined(separator: "\n"))
        }
    }

    @ViewBuilder private func question(_ mark: ImportMark, position: Int, of count: Int) -> some View {
        CapsLabel(text: language.string("\(position) of \(count)"), color: Ink.muted)
            .padding(.horizontal, 4).padding(.top, 16)
        Text("Is this a payment you already have?").font(AppFont.text(20, weight: .bold)).foregroundStyle(Ink.primary)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
        Text("Same day and amount, but some details differ.")
            .font(AppFont.text(14)).foregroundStyle(Ink.secondary).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 8)
        SettingsSection(language.string("In this file")) {
            booking(mark.payment, record: mark.record, differences: ImportPresentation.differences(of: mark), caption: nil)
                .padding(.bottom, 4)
        }
        ForEach(mark.candidates) { candidate in
            SettingsSection(language.string("In Aresium")) {
                booking(candidate.payment, record: candidate.record, differences: candidate.differences,
                        caption: ImportPresentation.differences(candidate.differences, language: language))
                SettingsDivider()
                if candidate.conflicts.isEmpty {
                    removeCopy(mark, candidate: candidate)
                } else {
                    // The details disagree, so these are two payments: the only answer is to keep both.
                    Text(verbatim: ImportPresentation.conflict(candidate.conflicts, language: language))
                        .font(AppFont.text(12.5)).foregroundStyle(Ink.secondary).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
        }
        Button {
            answer(mark.id, keeping: nil)
        } label: {
            BusyLabel(text: Text("Different payments, keep both"), busy: answering == .some(nil))
                .lineLimit(nil).minimumScaleFactor(1).multilineTextAlignment(.center).padding(.vertical, 8)
        }
        .buttonStyle(FormButtonStyle(accent: nil, busy: answering == .some(nil)))
        .whileWorking(model.working, tapped: answering == .some(nil))
        .padding(.top, 26)
    }

    /// "Same payment, remove the copy" as the foot of its candidate's card: a row of the card, in the soft red of
    /// Settings' deleting rows; the alert asks before the copy goes.
    private func removeCopy(_ mark: ImportMark, candidate: ImportMark.Candidate) -> some View {
        let tapped = answering == .some(.some(candidate.id))
        return Button {
            Task { await model.prepareMerge(mark.id, keeping: candidate.id) }
        } label: {
            HStack(spacing: 10) {
                BusyLabel(text: Text("Same payment, remove the copy"), busy: tapped, tint: FormButtonStyle.dangerInk)
                    .font(AppFont.text(15, weight: .medium))
                    .foregroundStyle(model.working && !tapped ? Ink.muted : FormButtonStyle.dangerInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowStyle())
        .whileWorking(model.working, tapped: tapped)
    }

    /// A payment of the check inside its card: where it came from, what differs (a candidate's), then its details as
    /// labelled lines; what differs is in full ink and semibold, what is the same in the secondary ink.
    private func booking(_ payment: LedgerPayment, record: LedgerImport?, differences: Set<ImportBookingEvidence.Field>,
                         caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let source = ImportPresentation.source(record, names: model.names, language: language)
            if source != nil || caption != nil {
                VStack(alignment: .leading, spacing: 3) {
                    if let source { Text(verbatim: source).font(AppFont.text(12.5)).foregroundStyle(Ink.muted) }
                    if let caption {
                        Text(verbatim: caption).font(AppFont.text(12.5, weight: .semibold)).foregroundStyle(Ink.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12).padding(.bottom, 2)
            }
            FactLines(lines: ImportPresentation.fields(payment, comparing: differences, language: language).map { field in
                FactLines.Line(label: field.label, value: field.value, quiet: !differences.contains(field.id),
                               strong: differences.contains(field.id))
            })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }

    private func answer(_ markID: String, keeping candidate: String?, plan: ImportMergePlan? = nil) {
        guard answering == nil else { return }
        answering = .some(candidate)
        Task {
            let finished = await model.answer(markID, keeping: candidate, plan: plan)
            answering = nil
            await changed()
            if finished { dismiss() }
        }
    }
}
