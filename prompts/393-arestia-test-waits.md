# 393: Arestia's tests wait for conditions, not fixed sleeps

Status: merged 2026-12-05 (PR #27; Claude Opus review on the API, two Codex fix checks, SAFE for 1234938)
Branch: `codex/393-arestia-test-waits` · Worktree: `../empire-ios-393-arestia-test-waits` · Model: `gpt-6.2-sol`, effort
`high` (a bounded change across 11 test files that needs a judgment per sleep about what the test waits for; Astra's
extra depth isn't needed for it and would use the weekly allowance about 3× faster)

## Goal

Arestia's unit tests stop failing on slow GitHub runners. Since 2026-12-03, six different Arestia tests have failed
there and passed on a re-run, on pull requests that never touched Arestia; those runs took 543–761 s against the usual
~350 s. Most of these tests sleep a fixed time (`try await Task.sleep(for: .milliseconds(80))`) and then assume the app
has reached a point (a request has left, the stream's end has been noticed), often racing a delayed fake answer
(`delay: .milliseconds(200)`). On a slow runner the app isn't there yet, and the test fails although the app is right.

## Read first

- `AGENTS.md` and `CLAUDE.md` (always)
- PR #26 (on `main`): the two fixes that show the pattern.
  - `Arestia/ArestiaTests/ReviewRound7Tests.swift`, `anAnswerCountsOnlyWhileItsPairingIsSaved`: the change happens
    inside `FakeTransport`'s `beforeReply`, so after the request has left and before its reply.
  - `Arestia/ArestiaTests/ReviewFindingsTests.swift`, `aCommandInTheRetryPauseChecksTheAddressAgain`: waits with
    `eventually { store.link != .live }` instead of 50 ms.
- `Arestia/ArestiaTests/TestSupport.swift`: `FakeTransport` (`answer(… delay:, beforeReply:)`, `sent`, `onPrepare`,
  `afterResume`), `MemoryKeys`, and `eventually`.
- The failures seen on GitHub, for orientation: `ForgetGateTests/aResultOfAForgottenFlatIsDropped` (an 80 ms sleep
  against a 200 ms answer, 2026-12-05 20:29) and `StoreRouteTests/repeatedEarlyClosesBoundChoicesInTheFirstMinute`
  (2026-12-05 02:19).

## Build

Go through every fixed-time wait in `Arestia/ArestiaTests` (`grep -rn "Task.sleep(for:" Arestia/ArestiaTests`: 54 on
2026-12-05, in 11 files) and the `delay:` answers that such a sleep races. Sort each into one kind and handle it:

1. **Waits for the app to reach a point, then acts or checks** (the kind that fails on slow runners): replace the sleep
   with a wait on that point. Prefer, in this order:
   - the fake's hooks: `beforeReply` to act while flatd holds a request; `onPrepare`/`afterResume` or a count of
     `transport.sent` to know a request has left;
   - `eventually { … }` on state the test can read (`@testable` gives access to `private(set)` properties);
   - a small gate in the test (an `AsyncStream` continuation the fake's `beforeReply` awaits and the test releases).

   A `delay:` that only kept a request in flight long enough for the sleep becomes a gate, or goes.
2. **Checks that something does not happen within a window** (for example "no second request within 300 ms"): leave the
   sleep. Add a one-line comment saying it is a check that nothing happens, if there isn't one already.
3. **Part of what is tested** (a timeout, a pause the app itself takes): leave it. If the test already has an injected
   clock (`RouteClock`), it should use that clock instead of real time.

Every test keeps its meaning: the same steps, in the same order, checking the same thing. Update comments that describe
the old timing. If a test can't be converted without changing what it checks, leave it and list it with the reason.

Also add one diagnostic: in `StoreRouteTests/repeatedEarlyClosesBoundChoicesInTheFirstMinute`, the expectations on the
counts of `/api/health` and `/api/scenes` print the list of paths when they fail (a `Comment`), so the next failure on
GitHub says what happened.

## Settled: do not re-open

- Tests only. No changes to app code (`Arestia/Arestia`, `Arestia/ArestiaShared`, `Shared/`). If a point can't be
  observed without an app change, list it instead.
- No retries in CI, no skipped tests and no longer time limits to get green.
- `RouteTLSTests` and `CrashingCopyTests` (real WebKit and TLS) are not part of this brief: they first need diagnostics
  in app code (a later brief).

## Out of scope

- Other apps' tests; `scripts/` and `.github/`; the timing budgets measured with `--timing`.

## API

None.

## Done when

- `bash scripts/test-unit.sh Arestia` passes. Run it **once** at the end, then stop; the lead repeats runs.
- The final message lists every sleep you changed and every one you left, as `file:line`, with its kind (1, 2 or 3).

## Final message

As in `AGENTS.md`: files changed, the exact test summary line, what is missing or doubtful.
