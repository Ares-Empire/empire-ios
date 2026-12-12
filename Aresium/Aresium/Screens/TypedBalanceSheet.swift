import SwiftUI

/// The typed-balance sheet (brief 426d), built like Add cash's window (`CashEntrySheet`): the account's name and what the
/// number is for, the balance and the day in a Settings card, Remove at the end while the account has a typed balance,
/// Save in the bar at the bottom, Cancel in the top-left corner (it asks before discarding what was typed). The words and
/// the work are `TypedBalanceModel`'s.
struct TypedBalanceSheet: View {
    @Bindable var model: TypedBalanceModel
    @FocusState private var typing: Bool
    @State private var confirmsRemove = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: model.name).font(AppFont.text(20, weight: .bold)).foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4).padding(.top, 16)
                            .accessibilityAddTraits(.isHeader)
                        Text("Type the booked balance at the end of that day, without pending payments. Aresium counts on from it with the account’s payments.")
                            .font(AppFont.text(13.5)).foregroundStyle(Ink.secondary).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4).padding(.top, 8)
                        fields.glassCard().padding(.top, 20)
                        FormNote(text: String(localized: "For an account in the red, type a minus before the amount."))
                            .padding(.top, 10)
                        if model.existing != nil { remove.padding(.top, 28) }
                    }
                    .padding(.horizontal, 18).padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                bottom.overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1) }
            }
            .makesWay(!model.hasChanges && model.working == nil)
            .background { Ink.background.ignoresSafeArea() }
            .navigationTitle(model.existing == nil ? Text("Type balance") : Text("Edit balance"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardingCancel(asks: model.hasChanges, question: Text("Discard this balance?")) { dismiss() }
                        .disabled(model.working != nil)
                }
            }
            .confirmationDialog(Text("Remove the typed balance?"), isPresented: $confirmsRemove, titleVisibility: .visible) {
                Button(role: .destructive) {
                    Task { if await model.remove() { dismiss() } }
                } label: { Text("Remove balance") }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The account’s balance then comes from its files alone, or stays unknown.")
            }
        }
        .tint(Ink.primary)
        .presentationBackground(Ink.background)
        .interactiveDismissDisabled(model.hasChanges || model.working != nil)
        .task {
            await model.load()
            #if DEBUG
            // Screenshots: `-typedBalanceAmount <text>` types an amount once the sheet has loaded (Cancel then asks);
            // `-typedBalanceStale` makes the shown revision stale, so Save meets the store's refusal.
            if let amount = LaunchArguments.value("-typedBalanceAmount") { model.amountText = amount }
            if LaunchArguments.current.contains("-typedBalanceStale") { model.debugStale() }
            #endif
        }
    }

    /// The balance (euros, a sign allowed: the numbers-and-punctuation keyboard has the minus) and the day, today unless
    /// an earlier one is picked.
    private var fields: some View {
        VStack(spacing: 0) {
            FieldRow(label: String(localized: "Balance")) {
                HStack(spacing: 8) {
                    TextField("", text: $model.amountText,
                              prompt: Text(verbatim: TypedBalanceAmount.field(0)).foregroundStyle(Ink.muted))
                        .keyboardType(.numbersAndPunctuation).submitLabel(.done).onSubmit { typing = false }
                        .multilineTextAlignment(.trailing).font(AppFont.amount(15))
                        .autocorrectionDisabled()
                        .accessibilityLabel(Text("Balance"))
                        .focused($typing)
                        .fieldBox { typing = true }
                        .frame(maxWidth: 170)
                    Text(verbatim: ReceiptAmount.euro).font(AppFont.amount(13, weight: .medium)).foregroundStyle(Ink.muted)
                }
            }
            SettingsDivider()
            FieldRow(label: String(localized: "Date")) {
                DatePicker(String(localized: "Date"), selection: $model.date, in: ...model.latestDate,
                           displayedComponents: .date)
                    .labelsHidden().environment(\.locale, AppLanguage.current.locale)
            }
        }
        .disabled(!model.editable)
    }

    /// Remove, as a receipt page's Delete: the soft red button at the end; it asks first.
    private var remove: some View {
        Button(role: .destructive) {
            confirmsRemove = true
        } label: {
            BusyLabel(text: Text("Remove balance"), busy: model.working == .remove, tint: FormButtonStyle.dangerInk)
                .foregroundStyle(FormButtonStyle.dangerInk)
        }
        .buttonStyle(FormButtonStyle(kind: .destructive, accent: nil, busy: model.working == .remove))
        .whileWorking(model.working != nil, tapped: model.working == .remove)
        .accessibilityIdentifier("removeTypedBalance")
    }

    /// The bar: why it can't save yet, or the store's refusal; Save.
    private var bottom: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let problem = model.problem {
                FormProblem(text: problem)
            } else if model.loaded, let missing = model.missing {
                Label { Text(verbatim: missing) } icon: { Image(systemName: "exclamationmark.circle") }
                    .font(AppFont.text(13)).foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            Button {
                typing = false
                Task { if await model.save() { dismiss() } }
            } label: {
                BusyLabel(text: Text("Save"), busy: model.working == .save)
            }
            .buttonStyle(FormButtonStyle(accent: nil, busy: model.working == .save))
            .disabled(!model.canSave && model.working != .save)
            .allowsHitTesting(model.working == nil)
            .accessibilityIdentifier("saveTypedBalance")
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
    }
}
