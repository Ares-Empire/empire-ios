# 391: Aresium, a receipt joins only the payment it still fits

Status: merged as PR23 (2026-12-05)
Branch: `codex/391-aresium-receipt-joins` · Worktree: `../empire-ios-391-receipt-joins` · Model: `gpt-6.2-sol`, effort `high` (data rules with races and their tests, a clear end; Astra would cost about 3× the allowance)
Review: one fresh Claude reviewer

## Goal

A receipt is never joined to a wrong bank payment, and a join the person made is never overwritten, because something
changed between reading and writing. Today only the answer to "Is this the same payment?" is checked in the ledger
(`PhoneLedger.answer`, brief 390). The receipt's page and automatic matching write without a check, and a refused answer
says nothing. When it goes wrong nobody sees it: the totals look plausible.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`, `docs/apps/aresium/receipts-and-cash.md`
- `Aresium/Aresium/Model/PhoneReceipts.swift` (all of it), the receipts part of `PhoneLedger.swift`, `ReceiptPage.swift`,
  `ReceiptCaptureModel.swift`, `importFiles` in `PhoneBackend.swift`
- `Screens/ReceiptCheckView.swift` (`ReceiptQuestionView`, `ReceiptQuestionSheet`), `Screens/ReceiptPageView.swift`
  (`ReceiptEditSheet`, `ReceiptJoinList`), and how `ContentView.swift` opens `receiptQuestions` (`ownWindows`)
- Tests: `ReceiptBookTests`, `ReceiptCorrectionTests`, `WindowComfortTests`, `CoverSheetTests`

## What goes wrong today

1. **The receipt's page.** "Join with a payment…" shows payments loaded earlier. A tap joins even if an import has joined
   the receipt since, or another receipt has taken that payment. A replaced join also leaves the old payment with the
   receipt's category.
2. **Automatic matching** (import, Save, Edit) reads, asks the engine, then joins unchecked. An answer given in between is
   overwritten. A receipt deleted in between makes the whole import look failed, though its payments are stored.
3. **Edit.** A question asked before a receipt's amount or date was changed stays in the queue, and its answer joins a
   payment chosen for the old values. And `updateReceipt` writes back the `paymentID` it read before the engine worked, so
   correcting only the shop can undo a join made meanwhile.
4. **A refused answer is silent.** The question is gone even when another of its payments is still free, and the line says
   the receipt waits, or that it belongs to a payment, as if the answer had counted. An error after an answer is lost too:
   the question leaves the queue first, so its sheet has closed.

## Build

### 1. One checked join in the ledger

Every join goes through one method of `PhoneLedger` that checks and writes in one step, without an `await` in between. It is
given the receipt as it was when the payments were chosen, and the payment. It joins only when all of this holds in the
store now:

- the receipt is there, is a card receipt and waits for its payment;
- it is still the same purchase: `ReceiptEdit.matchesAgain(asMatched, now)` is false;
- the payment is there and no other receipt has it;
- for automatic matching only: the person has not declined this payment for this receipt. By hand they may take one they
  declined before, as today.

Otherwise nothing changes, and the result says why: the receipt belongs to a payment already, the receipt was changed, or
the payment is taken. "None of these" goes through the same check of the receipt before it declines anything. There is no
unchecked `join` left that app code could call. What a join does (the category a payment not sorted takes, the payback rule,
`declined`) stays as it is.

### 2. One path for automatic matching

Save, Edit and import use one function that takes a receipt's id, reads the receipt, matches it, and joins through the
checked method. When the ledger refuses, it reads and matches again, at most three times in all, and then the receipt waits.
A receipt that has gone or no longer waits is not an error: the import goes on, and only joins that were made are counted.
Save and Edit then report what is true in the store.

Edit: whether the receipt leaves its payment, and which payment, declined list and `paidFrom` it keeps, is decided in the
ledger from what is stored at that moment, not from what was read before the engine worked.

### 3. Questions

- A queued question goes when its receipt has been joined (any way), deleted, or edited so that it is matched again.
- It leaves the queue only after the ledger has taken the answer. An error keeps it open and shows there.
- **A refused answer** is never replaced by an automatic join, since the person was just choosing. The question is built again from
  the receipt as it is now (the engine's exact match and candidates, without the declined ones). If there is something to
  choose, it stays in the same sheet with the line for it. If not, the sheet closes and the line shows where that sheet's
  result shows today: the banner after capture and after an import, the receipt's page after Edit.
- Tapping the payment the receipt already belongs to is simply a success.
- "Join with a payment…" passes the receipt the list was loaded for. Refused: the list loads again and shows the line. If
  the receipt no longer waits, the list closes and its page shows the receipt as it is, with the line.
- The line stands above the payments in the question and in the list, so that it is seen without scrolling, and VoiceOver
  reads it out when it appears.

The lines (English in the code, German in the catalog; one pure function in `ReceiptWording`, tested in both languages):

| When | English | German |
|---|---|---|
| taken, others to choose | That payment belongs to another receipt now. Choose another one. | Diese Buchung gehört jetzt zu einem anderen Beleg. Wähle eine andere. |
| taken, none left | That payment belongs to another receipt now. Nothing was joined. | Diese Buchung gehört jetzt zu einem anderen Beleg. Es wurde nichts verbunden. |
| changed, others to choose | This receipt was changed in the meantime. These payments fit it now. | Dieser Beleg wurde inzwischen geändert. Diese Buchungen passen jetzt zu ihm. |
| changed, none left | This receipt was changed in the meantime. Nothing was joined. | Dieser Beleg wurde inzwischen geändert. Es wurde nichts verbunden. |
| joined already | This receipt already belongs to a bank payment. Nothing was changed. | Dieser Beleg gehört schon zu einer Buchung. Es wurde nichts geändert. |

Check that the German words for payment, receipt and joining are the ones the catalog uses already, and follow the catalog
where they differ.

### 4. Notes

Update `docs/apps/aresium/receipts-and-cash.md`: what is checked and where, in place of the sentence about
`PhoneLedger.answer`. No history, only how it is now.

## Settled: do not re-open

- A receipt that has a payment is never moved straight to another one: the page offers joining only while it waits, so
  Unjoin comes first. No join replaces a join.
- Only a new total, date, currency or card/cash makes it another purchase. A new shop or category doesn't (owner's rule,
  brief 33).
- Only an exact single match joins by itself (D8).
- No new store version, no change to the export, the engine or its bundle.

## Out of scope

- The order in which the app's windows open (`DashboardCoverMarks.swift`, the cover gate, `ownWindows`' order): its own
  brief follows. Change there only what keeping an open question in the queue needs, and say so.
- Unjoin, cash entries, paybacks, undoing an import, the look of the screens beyond the line.

## API

None.

## Done when

- `bash scripts/test-unit.sh Aresium` passes. Every case has a test that fails on today's code for the reason it names.
  A DEBUG hook like `beforeSort`, called between the match and the join, makes the races certain instead of lucky:
  1. the page's list is open, an import joins the receipt: refused, the join and both payments as they were;
  2. the page's list is open, another receipt takes the payment: refused, the list without it;
  3. an answer, and separately a join by hand, between an import's match and its join: the person's choice stays;
  4. the same for Save and for Edit: another receipt takes the payment in between;
  5. "None of these" in between: the import doesn't join a declined payment;
  6. a receipt deleted, or changed to cash, in between: the import succeeds and its counts are true;
  7. a queued question whose receipt gets a new total: gone from the queue; a late answer joins nothing, a late "None of
     these" declines nothing;
  8. a refused answer with another free payment: the question stays with what is left, and answering it works;
  9. only the shop corrected while an import joins the receipt: the join stays;
  10. an error while answering: the question is still there and shows it;
  11. each of the three places that ask (capture, Edit, after an import) shows the right line, with and without payments left.
- `python3 scripts/strings.py check` says 0 problems.
- On your simulator: the refused answer with payments left and the list on the receipt's page after a refusal, each in German in light and
  dark, as `build/391-*.png`. Add a DEBUG launch argument for it if needed, next to `-sampleReceiptQuestion`, and
  name it in the notes. Also one at the largest text size.

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, what is missing or doubtful. Also list every
place that writes a receipt's `paymentID` after your change, and why each is safe.
