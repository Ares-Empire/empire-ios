# 404: Aresium, a bank format send never carries a payment's text

Status: merged (aresium PR5, ares-empire PR8 deployed 6 Dec ~22:25, empire-ios PR37)
Repos: `aresium` (the engine), `ares-empire` (the account server's hook), `empire-ios` (the engine bundle). A worktree
per repo, branch `<builder>/404-bank-format-header` in each (`<builder>` is `codex` or `claude`).
Model: set at launch (see the job's start line) · Review: full (privacy): finders from both families, each blocking or
material finding checked by the other family (`review-verify`)

## Goal

"Help Aresium learn your bank" sends an unknown bank's file layout (`bank_formats`), and the app promises "never a
payment, an amount, an IBAN or a name". A privacy check before the 1.0 release (2026-12-06) found that the promise can
break: when a CSV has no header row and its first line is text only, the guesser takes that line as the header
(`aresium/src/engine/readers/guess.ts` `findHeader`, ~61-70; copied into `header` at ~156, into what is sent at
`share.ts` ~137), and the line goes to the server, which keeps it and emails it to the owner. Three made-up files show
it (header sent, app filter ok, server ok):

| File | Header that would be sent |
|---|---|
| An undated first row | `["","EUR (7)","Example Person","Rent payment","Transfer"]` |
| A pending first row, no date or amount | `["","","Example Person","Rent payment","Transfer"]` |
| No header, a title line `Example Person;Girokonto;Example Bank` | `["Example Person","Girokonto","Example Bank"]` |

The files and the check script are in `/private/tmp/claude-501/s/363768922939/scratchpad/f1` (`check.cjs`, `csv/`,
`probe/rule.ts`, the rule measured against every bank fixture). Copy what you use into the repos' tests: that folder
is temporary.

After this brief, a layout whose `header` is not clearly a header is never offered and never accepted, and the server
keeps nothing from a bank send beyond the bank's name and the layout.

## Build

1. **Engine (`aresium`).** `shareableLayout` (`src/engine/readers/share.ts`) refuses a layout with a header unless
   the cell over the date column and the cells over the amount column (or the money-out and money-in columns) are
   header words the guesser itself recognises. Move those word lists out of `guess.ts` into one module both use (add
   "gross"/"brutto", so PayPal-style files pass). A headerless layout (`header: []`) stays shareable as today. Tests:
   the three files above are refused; every bank fixture the guesser can read is still shareable, or the report names
   each exception and why. Run the engine's full test suite. Follow `aresium/AGENTS.md`.
2. **Server (`ares-empire`, `accounts/pb_hooks/lib/bank-formats.js` `problem()`).** The same rule, so builds
   already on TestFlight are covered without a new app build. One source of truth for the word list: for example a
   JSON file in the engine, copied to the server by a script, with a server test that fails when the copy differs from
   the engine's (skipped when `~/aresium` isn't there). Tests for the three files and a normal layout. Follow
   `ares-empire/CLAUDE.md` for the account server.
3. **Server: keep only what is needed.** The `bank_formats` and `bank_requests` create hooks store no `app_version`
   and no `language` any more (blank them before saving, or drop them; the refusal's language already comes from the
   request's `Accept-Language`). The owner's email loses those two lines. Say in the report whether old records
   should be cleared, and how (don't run anything on the live server).
4. **App (`empire-ios`).** Refresh the bundled engine (`scripts/aresium-engine.sh`) and run
   `bash scripts/test-unit.sh Aresium`. The texts "never a payment" (`FileCheckSend.swift`) and "What is sent?" stay
   true; change no wording unless a text now says something false, and then say so.
5. **Docs:** `ares-empire/docs/PRIVACY.md` (what the server keeps from a bank send), `empire-ios/docs/APP-STORE.md`
   → App Privacy (why the bank sends are Other User Content and nothing else), `docs/apps/Aresium.md` topic file for
   the bank sends if it describes what is stored.

## Done when

- The engine's tests, the server's tests and `bash scripts/test-unit.sh Aresium` pass; the three files are refused
  by both the engine and the server; the fixtures table is in the report.
- Report: per repo, files changed and why; test results; the fixture measurement; anything that couldn't be done.

## Rules

- Don't commit, push or deploy; leave changes in the three worktrees for the lead. Pushing `ares-empire` main deploys
  the server, so only the lead merges it, after the review.
- Made-up data only; all three repos are public.
- One Xcode build or test at a time on this Mac (other agents build too): `pgrep -fl xcodebuild` first, wait while
  another runs; the Mac was very loaded tonight, so retry an odd failure once. Never run CPU stress.

## Out of scope

- Fixing `findHeader` itself (how files import): a separate brief if wanted.
- The support form (brief 402), the IP addresses in the server's request logs (an owner decision), the app's look.
