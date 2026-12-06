# 399: Arestia's CI failures after brief 393: find each cause, then fix the test or report the app

Status: merged 2026-12-06 (PR #32; build `gpt-6.2-sol` xhigh; Claude Opus review SAFE for 3d3def2 with one material
finding; lead's fixes; Codex fix checks NOT SAFE for 2766e58, then SAFE for 2a4a278). Outcome: the token test, the
first-unreachable test and the policy-lookup test were test races (A); the TLS route tests and the crashing-copy test
now print a route trace or their step when they fail (C); no app fault found (B: none).
Branch: `codex/399-arestia-ci-flakes-2` · Worktree: `../empire-ios-399-arestia-ci-flakes-2` · Model: `gpt-6.2-sol`,
effort `xhigh` (each failure needs a careful read of concurrent route, stream and WebKit code to find what can happen
in which order; Sol at its highest effort first, Astra only if Sol can't find the causes)

## Goal

Arestia's unit tests stop failing on GitHub for reasons that have nothing to do with the change under test. Brief 393
(PR #27, merged 2026-12-05 22:43) replaced fixed sleeps with waits on conditions. Since then the Arestia job failed in
5 of about 24 finished runs, each time on a pull request or push that changed nothing in Arestia, and a re-run passed.
Those runs took 351–745 s for the whole suite (passing runs: 324–742 s), so not every failure is slowness.

This brief is diagnosis first. For each failure, find from the code what order of events makes it fail, then sort it:

- **A. The test races the app, and the app is right:** fix the test, as brief 393 did (`prompts/393-arestia-test-waits.md`:
  the fake's hooks, `eventually`, a gate, or the injected `RouteClock`).
- **B. The app does something wrong in that order:** do not change the test to pass and do not fix the app here. Write
  down the order of events and the app code involved (`file:line`); the lead decides the follow-up.
- **C. The cause can't be found from the code:** add diagnostics so the next failure on GitHub says which case it was.

## The failures

| GitHub run (job) | When (UTC) | Test | Failure |
| --- | --- | --- | --- |
| 47581141006 (145867062584) | 12-05 23:17 | `StoreReviewTests/aCommandInTheRetryPauseChecksTheAddressAgain` | `transport.sent.dropFirst(before).allSatisfy { Authorization == nil }` failed |
| 47596641466 (145915057741) | 12-06 02:26 | the same test | the same |
| 47583815616 (145875476129) | 12-06 00:03 | `StoreRouteTests/firstUnreachableChoiceAfterHealthyStreamEndsIsOffline(pong:)` | `eventually { events.sent.count == stream && events.sent.last?.url?.host() == host }` failed (in `snapshot(on:stream:)`, so the first stream on the remote route never came within 10 s) |
| 47596641466 (145915057741) | 12-06 02:26 | `RouteTLSTests/uncachedColdLaunchAwayLoadsThePage` | "3D page not ready after first try unreachable after 4.5 s, then 4.6 s … remote: nothing" |
| 47596641466 (145915057741) | 12-06 02:26 | `RouteTLSTests/routePinsRejectOppositeKeyBeforeAnyRequest` | `paired.remote` failed |
| 47601636688 (145930950492) | 12-06 03:07 | `RemoteRouteTests/abandonedPolicyLookupCannotDispatch(homeWins:)` | `start.duration(to: ContinuousClock().now) < .milliseconds(1500)` failed |
| 47618118961 (145984147677) | 12-06 06:57 | `CrashingCopyTests/tryAgainAfterACrashingCopyFetchesFlatdsPageWhole` | "Test exceeded execution time allowance of 1 minute" (also once on 12-05 20:09, suite 761 s) |

`RouteTLSTests/uncachedColdLaunchAwayLoadsThePage` also failed five times between 12-03 and 12-05; in run 47555092394
no connection reached the fake remote flatd within the 4 s probe cap. Read any job's full log with
`gh api repos/Ares-Empire/empire-ios/actions/jobs/<job id>/logs`.

## What to do per failure

1. **`aCommandInTheRetryPauseChecksTheAddressAgain`** (twice). The test guards that no request carries the token
   (`Authorization`) to an address that no longer counts. Find every request that can be sent after `before` is taken
   and with the token: the fan command itself, the stream's own retry, a reload of scenes or devices, anything else.
   - If the fan command can go out with the token in some order: that is **B**, a token sent where it shouldn't go.
     Report it; the test stays as it is.
   - If it is another request that the app's design allows (show the design with `file:line`, for example a retry
     that by design still trusts the address within its pause), narrow the check to the requests the test is about
     and say why in a comment.
   - Either way, make the failure print every request after `before`: method, host, path, and whether it carried the
     token (a `Comment`).
2. **`firstUnreachableChoiceAfterHealthyStreamEndsIsOffline(pong:)`** and **the two `RouteTLSTests`**: in all three
   the first choice of the remote route never happened. Look for a shared cause first: an order of events in the
   route choice (`HomeRoute.select` and what it calls), the probe's real-time 4 s cap where a `RouteClock` should
   apply, or the fake (`FakeEvents`, the TLS fixtures and their fake remote flatd).
   - If it isn't clear from the code, add diagnostics: the route choice keeps a short trace (path, each probe's start
     and end, its URL after any redirect, its error), and the failure lines of these tests print it. For
     `RouteTLSTests`, also print what the fake remote flatd saw (a connection, the TLS handshake, a request, and when).
   - The trace may need a small addition to app code: it only records, never changes a decision or a timing, and costs
     nothing when nobody reads it.
3. **`abandonedPolicyLookupCannotDispatch(homeWins:)`**: the `< 1500 ms` bound is real time. Find what it guards
   (probably that `run` returns without waiting for the stalled marker read) and check that property in a way that
   doesn't depend on the runner's speed, for example that `run` returned while the stall was still held. If no such
   check is possible, leave the test as it is and say why.
4. **`tryAgainAfterACrashingCopyFetchesFlatdsPageWhole`** (twice): find which `await` waits for good: a document commit
   that never comes because a later load replaced its navigation, a request the fake never sees, or something else.
   - An order of steps in the test that can wait forever is **A**: fix the order.
   - Otherwise **C**: each wait reports its step when it runs too long. Bound each step (well inside the minute)
     and on failure name the step and the coordinator's state (`shown`, `page.problem`, the requests seen), so a hang
     no longer ends as a bare time limit. The one-minute limit itself stays.

## Read first

- `AGENTS.md` and `CLAUDE.md` (always)
- `prompts/393-arestia-test-waits.md` and PR #27: the pattern for **A**.
- `Arestia/ArestiaTests/TestSupport.swift`: `FakeTransport` (`answer(… delay:, beforeReply:)`, `sent`, `onPrepare`,
  `afterResume`), `FakeEvents`, `RouteClock`, `BlockingStep`, `AsyncStep`, `eventually` (10 s default).
- `scripts/test-unit.sh`: how the TLS fixtures and fake flatds start (`ARESTIA_ARRIVALS`, `ARESTIA_HOME_FLATD`,
  `ARESTIA_REMOTE_FLATD`).

## Settled: do not re-open

- No retries in CI, no skipped or disabled tests, no longer time limits or caps to get green: the one-minute limit,
  the app's 4 s probe cap and `eventually`'s 10 s stay. A real-time bound in a test may only be replaced by a check of
  the same property that doesn't depend on the runner's speed.
- App code (`Arestia/Arestia`, `Arestia/ArestiaShared`, `Shared/`): only the recording-only diagnostics in item 2.
  No change to what the app decides or when.
- Never loosen a check of where the token goes. If such a check fails in some order, that order is reported (**B**).

## Out of scope

- Other apps' tests; `scripts/` and `.github/` (whether every app's suite has to run on every change is a separate
  question); the size of the 4 s probe cap (if the trace suggests it is too short for a slow phone too, say so).

## API

None.

## Done when

- `bash scripts/test-unit.sh Arestia` passes. Run it **once** at the end, then stop; the lead repeats runs. Don't run
  other heavy work on the Mac meanwhile: it is shared, and a live check elsewhere needs it calm.
- Push the branch and open a pull request. Do not merge.

## Final message

As in `AGENTS.md` (files changed, the exact test summary line, what is missing or doubtful), and per failure: the cause
you found with `file:line`, its kind (**A**, **B** or **C**), and what you changed. List every app-code line you added.
