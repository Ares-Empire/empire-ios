# 402: Contact & support without a login asks for the sender's name, so Aresium's privacy label can say "Data Not Collected"

Status: merged (PR36, 2026-12-06)
Branch: `claude/402-support-name-required` · Worktree: `../empire-ios-402-support-name-required` · Model: a fresh Claude
agent on Opus (a form's look and a small rule in `Shared/`; clear style rules) · Review: one fresh Codex reviewer

## Goal

Aresium keeps people's data on their iPhone; the owner wants its App Store privacy label to say so (2026-12-06). Apple's
label counts as "collected" what a person sends to us and we keep, unless it meets every condition of Apple's
optional-disclosure exception (https://developer.apple.com/app-store/app-privacy-details/): optional, not the app's
main use, rare, entered by the person in the app's own form, clear what is sent, **the person's name shown prominently
in the form alongside the other data**, and sent by the person's own choice each time. The no-login "Contact &
support" form meets all of them except the name, which is optional today. After this brief the name is a required
field at the top of that form, and the docs and Aresium's privacy manifest say the support data falls under the
exception (owner, 2026-12-06: "yes A").

## Read first

- `AGENTS.md`, `CLAUDE.md` (→ The look, → Languages, → Privacy and safety, → Building, testing, screenshots)
- `docs/SHARED.md` → the support section; `Shared/Support/SupportSheet.swift` (`replyBox`: the no-login Email and
  "Name (optional)" fields), `Shared/Support/SupportForm.swift` (`email`, `name`, what makes Send possible, what is
  sent), `Shared/Support/SupportMessage.swift` (`ContactMessage`), their tests
- `docs/APP-STORE.md` → "App Privacy" (the table and "Why these and not others"), `Aresium/Aresium/PrivacyInfo.xcprivacy`
- Which apps use the no-login form: Aresium and Arestia (`EmpireAppIdentity`, no account). Apps with an account send
  account feedback and are unchanged.

## Build

1. **The form** (no-login only): the name comes first, as a required field ("Name", German "Name"), then Email; both
   in the existing `glassCard` box. Send is possible only with a name (trimmed, not empty) and a valid email, as the
   email is checked today; whatever the form shows when Send isn't possible yet follows the existing pattern for the
   email. Keep the server's length limit for the name if `ContactMessage` or the server has one (read
   `ares-empire`'s contact route: `~/ares-empire` → the hub's contact/feedback endpoint; don't change the server). If
   the form has no line saying what is sent with the message (the app's version, iOS version, language), add one short
   quiet line under the box in the app's words; if it has one, make sure it names the name and email too.
2. **Tests**: Send needs the name; a name of only spaces doesn't count; the message carries the trimmed name; the
   account form is unchanged. Update tests that pinned "Name (optional)".
3. **Strings**: `scripts/strings.py sync`, German via `fill` (Shared table), `check` = 0. Remove "Name (optional)"
   from the Shared catalog only if nothing else uses it (`AccountSheets.swift` uses it for account creation: keep it).
4. **Aresium's privacy manifest**: Email Address, Name and Customer Support are no longer declared as collected (the
   support form falls under Apple's optional-disclosure exception); say so in a comment where they stood, naming the
   conditions. Other User Content (not linked; the bank's name and file layout from "Help Aresium learn your bank" and
   "Tell us about your bank") stays: those sends are anonymous on purpose and carry no name, so the exception can't
   apply to them. Arestia's manifest stays as it is (internal TestFlight only); mention that in the report.
5. **`docs/APP-STORE.md` → App Privacy**: Aresium's row becomes "User Content → Other User Content (not linked)" only,
   and "Why these" explains the exception for Contact & support (each condition and where the app meets it) and why
   the bank sends stay declared. `docs/SHARED.md`'s support section: the name is required without a login, and why.

## Done when

- `bash scripts/test-unit.sh Aresium` and `bash scripts/test-unit.sh Arestia` pass; `scripts/strings.py check` = 0.
- Screenshots `build/402-*.png` of the support sheet without a login, in Aresium (German and English, light and dark,
  largest text once) and once in Arestia, with the name empty (Send not possible) and filled.
- Report: files changed, test and strings results, the screenshot list, and anything in the server's contact route
  that doesn't fit a required name.

## Out of scope

- The bank sends' forms and what they send; the server; the account forms; the privacy policy on the website (the
  lead checks it).
- Brief 400 (import screens, `DashboardScreens.swift`) and brief 401 (`NumbersScreen.swift`) run in parallel: don't
  edit those files.

## Rules for this Mac

One Xcode build or test at a time (two other builders and other sessions build too): check `pgrep -fl xcodebuild`
before you start one and wait while another runs. Your own named simulator (iOS 27.0), deleted at the end; derived
data in `build/`. Bash sandbox off for Xcode, `axe` and `simctl`. Made-up data only; this repo is public. Don't commit
or push; leave the changes in the worktree for the lead.
