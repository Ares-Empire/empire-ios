import SwiftUI

struct ImportHistoryScreen: View {
    let phone: PhoneBackend
    let changed: () async -> Void
    @State private var entries: [ImportListEntry]?
    @State private var problem: String?
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            if let entries {
                if entries.isEmpty {
                    FormNote(text: String(localized: "No imports yet."))
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SettingsDivider() }
                            NavigationLink {
                                ImportDetailScreen(model: ImportDetailModel(phone: phone, entry: entry), changed: changed)
                            } label: {
                                ImportFacts(entry: entry, language: AppLanguage.preferred([locale.identifier]))
                                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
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
        do { entries = try await phone.ledger.importList() }
        catch { problem = error.ledgerFailureMessage }
    }
}

private struct ImportFacts: View {
    let entry: ImportListEntry
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: ImportPresentation.title(entry.record, language: language))
                .font(AppFont.text(16, weight: .semibold)).foregroundStyle(Ink.primary)
            if !entry.record.earlier {
                Text(verbatim: ImportPresentation.date(entry.record, language: language))
            }
            Text(verbatim: entry.accountName)
            if let range = ImportPresentation.range(entry, language: language) { Text(verbatim: range) }
            if !entry.record.earlier {
                Text(verbatim: ImportPresentation.counts(entry.record, language: language))
                if entry.record.markedCount == 1 { Text("1 marked at import") }
                else if entry.record.markedCount > 1 { Text("\(entry.record.markedCount) marked at import") }
            }
        }
        .font(AppFont.text(13))
        .foregroundStyle(Ink.secondary)
        .accessibilityElement(children: .combine)
    }
}

private struct ImportDetailScreen: View {
    @State var model: ImportDetailModel
    let changed: () async -> Void
    @State private var confirming = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let entry = model.entry {
                    ImportFacts(entry: entry, language: AppLanguage.preferred([locale.identifier]))
                    if entry.openMarks > 0 {
                        NavigationLink {
                            ImportReviewScreen(model: ImportReviewModel(phone: model.phone, importID: entry.id)) {
                                await model.load()
                                await changed()
                            }
                        } label: {
                            SettingsRow(title: ImportPresentation.openChecks(entry.openMarks))
                        }
                        .buttonStyle(SettingsRowStyle()).glassCard()
                    }
                    Button {
                        Task {
                            await model.prepare()
                            confirming = model.plan != nil
                        }
                    } label: {
                        SettingsRow(title: String(localized: "Delete import…"), trailing: .none, tint: FormButtonStyle.dangerInk)
                    }
                    .buttonStyle(SettingsRowStyle()).glassCard()
                    .disabled(model.working)
                }
                if model.working { ProgressView().tint(Ink.secondary) }
                if let problem = model.problem { FormProblem(text: problem) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .background { Ink.background.ignoresSafeArea() }
        .navigationTitle("Import details")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.phone.summary) { await model.load() }
        .onChange(of: model.phone.importEdit) { Task { await model.load() } }
        .sheet(isPresented: $confirming, onDismiss: model.cancel) {
            confirmation
        }
    }

    private var confirmation: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.changedPlan { FormNote(text: String(localized: "The data changed. Review the updated deletion.")) }
                    if let plan = model.plan {
                        let language = AppLanguage.preferred([locale.identifier])
                        let lines = ImportPresentation.deletion(plan, earlier: model.entry?.record.earlier == true, language: language)
                        ForEach(lines, id: \.self) { Text(verbatim: $0) }
                        Button(role: .destructive) {
                            Task {
                                if await model.delete() {
                                    confirming = false
                                    await changed()
                                    dismiss()
                                }
                            }
                        } label: {
                            Text("Delete").frame(maxWidth: .infinity, alignment: .leading).minimumTapArea()
                        }
                        .foregroundStyle(FormButtonStyle.dangerInk)
                        .disabled(model.working)
                    }
                    if model.working { ProgressView().tint(Ink.secondary) }
                    if let problem = model.problem { FormProblem(text: problem) }
                }
                .font(AppFont.text(15))
                .foregroundStyle(Ink.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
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

struct ImportReviewScreen: View {
    @State var model: ImportReviewModel
    let changed: () async -> Void
    private struct MergeChoice {
        let markID: String
        let candidateID: String
    }
    @State private var merge: MergeChoice?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let language = AppLanguage.preferred([locale.identifier])
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let marks = model.marks, let mark = marks.first {
                    Text("Is this a payment you already have?")
                        .font(AppFont.text(21, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text("Same day and amount, but the name or description differs.")
                        .foregroundStyle(Ink.secondary)
                    Text("\(model.answered + 1) of \(model.answered + marks.count)")
                        .foregroundStyle(Ink.secondary)
                    comparison(mark, language: language)
                    Button {
                        answer(mark.id, keeping: nil)
                    } label: {
                        Text("Different payments, keep both").minimumTapArea()
                    }
                    .buttonStyle(FormButtonStyle(accent: nil))
                    .disabled(model.working)
                } else if model.marks != nil {
                    FormNote(text: String(localized: "No payments to check."))
                } else if model.problem == nil {
                    ProgressView().tint(Ink.secondary)
                }
                if let problem = model.problem { FormProblem(text: problem) }
            }
            .font(AppFont.text(14))
            .foregroundStyle(Ink.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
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
        .alert("Same payment, remove this copy?", isPresented: Binding(get: { merge != nil }, set: { if !$0 { merge = nil } }),
               presenting: merge) { choice in
            Button("Remove copy", role: .destructive) {
                answer(choice.markID, keeping: choice.candidateID)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("A category or name you gave to this copy is removed. Its receipts wait for a payment again. Its payback links and fixed-cost marks are removed.")
        }
    }

    private func comparison(_ mark: ImportMark, language: AppLanguage) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            booking(mark.payment, title: language.string("In this file"), language: language)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard()
            VStack(spacing: 10) {
                ForEach(mark.candidates) { candidate in
                    VStack(alignment: .leading, spacing: 7) {
                        booking(candidate.payment, title: ImportPresentation.candidate(candidate.record, language: language), language: language)
                        Button { merge = MergeChoice(markID: mark.id, candidateID: candidate.id) } label: {
                            Text("Same payment, remove this copy").minimumTapArea()
                        }
                        .buttonStyle(.plain)
                        .font(AppFont.text(13, weight: .semibold))
                        .disabled(model.working)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard()
                }
            }
        }
    }

    private func booking(_ payment: LedgerPayment, title: String, language: AppLanguage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(AppFont.text(14, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(verbatim: PaymentWording.date(payment.bookingDate, language: language) ?? payment.bookingDate)
            Text(verbatim: ImportPresentation.amount(payment, language: language))
            Text(verbatim: ImportPresentation.bookingPart(payment.counterparty))
            Text(verbatim: ImportPresentation.bookingPart(payment.text))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func answer(_ markID: String, keeping candidate: String?) {
        Task {
            let finished = await model.answer(markID, keeping: candidate)
            await changed()
            if finished { dismiss() }
        }
    }
}
