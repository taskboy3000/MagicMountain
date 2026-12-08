# 02b — Test Suite Audit: Synthesis (2026-12-07)

Fact map: `docs/review/02a-test-suite-map.md`. Baseline timings:
`docs/review/01-baseline.md`. All claims below were independently re-verified
against the working tree unless marked (agent-reported).

## The three complaints, answered with evidence

### 1. "Slow / brittle to run"

- Suite is 91–102 s serial. 16 files ≥ 2 s account for 61% of runtime
  (`session_cap.t` 10.9 s, `bot_simulate.t` 7.4 s, `session.t` 5.2 s).
- Root cost pattern: **71/76 files create a tempdir and boot a full app**;
  login boilerplate is duplicated in 15+ web tests. Per-file fixed cost
  dominates; assertions are the cheap tail.
- The time-budget gate (`bin/check_test_budget`) is relative-only
  (1.3× a stale Aug-13 baseline) with a soft 90 s warning. It cannot force
  trimming.
- **22 of 31 web integration tests never run on CI** — hardcoded
  `plan skip_all => 'skipping web integration test in GitHub CI'`
  (verified, line 5 of each file). CI's only web-layer exercise is
  `bin/walkthrough`.

### 2. "Tests implementation, not behavior"

- ~90 call sites reach private `_`-prefixed methods; ~25 touch `->table`
  internals (AGENTS.md forbids both). Tests are welded to implementation
  seams, so refactors break tests while behavior bugs survive.
- `t/maintenance_backup.t` **re-implements the backup logic inline and
  tests its own copy** (verified: comment says "Test the backup logic
  inline, same as Maintenance::_backup_data"). Production can change; this
  test stays green. Pure false confidence.
- 13 files assert exact HTML markup strings — brittle against cosmetic
  template changes, yet they only run locally anyway.
- Zero mocking, but hand-rolled `Fake*` packages (FakeApp, FakeLogger,
  FakeSeason, FakeDispositionStore) mirror the implementation's shape,
  which is mocking by another name with less maintenance support.

### 3. "False confidence"

- **The HTTP layer has zero CI coverage.** Routing, controllers, templates,
  session handling — the entire surface players touch — is verified only on
  one developer's machine. An 85% statement-coverage gate and 877 green
  local tests coexist with this hole.
- `t/prospecting_events.t` is 96% dead code (362/375 lines after
  `done_testing()` + `__END__`, verified; header says "flaky and need
  rebuilding"). Dead files in the suite train people to ignore the suite.
- `t/TestAuth.pm` is a dead helper (0 users, agent-reported).
- Redundancy without focus — the suite spends effort five ways on the same
  ground:
  1. **Season lifecycle**: 7 files (create_season, end_season,
     season_numbering, season_lifecycle, season_end_web, season_recap,
     command_advance_day)
  2. **Market visit**: 5 files (767-line unit test + 430-line web test +
     stand_pat/dynamics/faction_state)
  3. **Sessions/auth**: 5 files + login boilerplate in 15+ more
  4. **Shed/decay**: 4 files
  5. **Bot maintenance/rollover**: 5 files, two independently driving the
     same callback and asserting the same day-advance behavior
- Coverage measures statements, not bug-catching. Nothing in the suite is
  validated by mutation or by historical bug reproduction.

## Reactor/CI hypothesis (experiment in flight)

TestEnv.pm (lines 12–15) attributes the CI skips to "flaky
Mojo::Reactor::EV race conditions". The app genuinely uses
`Mojo::IOLoop->subprocess/timer/recurring` (DailyMaintenance.pm:190–221,
MagicMountain.pm:467–472), so the reactor is live in tests.

Hypothesis: forcing the pure-Perl `Mojo::Reactor::Poll` reactor
(`MOJO_REACTOR=Mojo::Reactor::Poll`) removes the EV dependency that makes
CI behavior nondeterministic. Experiment: full suite run with Poll forced —
result to be appended below.

If Poll is stable, the fix is cheap: set the env in `TestEnv.pm` and in the
CI workflow, then delete the 22 `skip_all` lines and let CI run the web
layer for real.

EXPERIMENT RESULT (2026-12-07): **Full suite PASSES with
`MOJO_REACTOR=Mojo::Reactor::Poll` forced — 76 files, 877 tests, 81 s
wall clock** (vs 91–102 s on the default reactor; same machine, background
load differing). Poll is functionally compatible with everything in the
suite. This does not prove the CI flakiness was EV-specific — only CI can
show that — but it proves the blocker to re-enabling the 22 skipped files
is removable: set the env in `TestEnv.pm` + CI workflow, delete the 22
`skip_all` lines, and let CI adjudicate. If tests fail on CI with Poll,
those are real bugs (or real races) that the skips have been hiding.

## What this means for the rewrite direction

The suite's problems are structural, not cosmetic:

1. **No shared fixture strategy** → every test pays full boot cost and
   re-derives the world. A single `TestWorld` builder (app + account +
   character + season, one call) would collapse boilerplate and make the
   15 redundant clusters mergeable.
2. **Tests aimed at internals** → they protect the current code shape, not
   the game's behavior. The ~90 private call sites should become public-API
   tests or be deleted with the code they probe.
3. **Flakiness handled by amputation** (skip_all, dead files) instead of
   root cause. The web layer is the most player-visible code in the game and
   has the least real verification.
4. **Gates measure the wrong thing** (statement coverage, relative time
   budget) and are enforced locally while CI runs a reduced suite — the
   documented quality bar and the actual quality bar diverge.