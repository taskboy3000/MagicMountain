# 01 — Baseline Measurements (2026-12-07)

Measured on the current HEAD (`b8cade7`), macOS, working tree clean except
untracked review/scratch files.

## Headline numbers

| Metric | Value |
|--------|-------|
| Perl modules (`lib/**/*.pm`) | 86 files, 12,338 lines |
| Test files (`t/*.t`) | 76 files, 13,711 lines |
| Tests / assertions | 877 across 76 files (~11.5 per file) |
| Full suite wall clock | 91–102 s serial, **all passing** |
| Test-budget baseline | 88 s recorded 2026-08-13, target 90 s (`bin/check_test_budget`) |
| Current suite vs budget | **Over target** (91 s > 90 s); within 1.3× baseline factor |
| `bin/walkthrough` | 32 checks, 2.2 s, all pass |
| `make verify` | 7 s, passes (flags 10 unused CSS classes) |
| JavaScript | 701 lines total (`ambient.js` 183, `app.js` 138, `game.js` 380) |
| `GAME_ARCHITECTURE.md` | 128 KB single document |
| `docs/` | 30 entries incl. duplicate/overlapping design docs |
| Project history | First commit 2026-05-27, last commit 2026-10-18 (~6.5 months, dormant since) |
| Coverage gate | 85% statement coverage required (`make verify-coverage`) |

## Where test time goes (per-file, second run)

Total per-file time: 101 s. **16 files ≥ 2 s account for 61.8 s (61%).**

| File | Time |
|------|------|
| t/session_cap.t | 10.9 s |
| t/bot_simulate.t | 7.4 s |
| t/session.t | 5.2 s |
| t/nav_web.t | 4.1 s |
| t/maintenance_window_deadline.t | 3.7 s |
| t/fragment_web.t | 3.3 s |
| t/game_web.t | 3.3 s |
| t/result_web.t | 3.2 s |
| t/market_visit_web.t | 3.2 s |
| t/controller_web.t | 3.1 s |
| t/home_web.t | 2.9 s |
| t/bot_routine.t | 2.7 s |
| t/skills_web.t | 2.5 s |
| t/shed_web.t | 2.2 s |
| t/prospecting_web.t | 2.1 s |
| t/bot_agent.t | 2.1 s |

Structural pattern: there are **15 `*_web.t` files**, each booting a full
Mojolicious app in a tempdir (~1–3 s each). App boot + login + fixture setup
dominates each file; the actual assertions are a small tail of each.

## Observations (factual)

1. **Tests outgrow the code.** 13.7k test lines vs 12.3k lib lines. 877
   assertions for 86 modules — low assertion density per file implies
   heavy integration-style setup, not fine-grained behavioral coverage.
2. **Budget gate exists but is toothless.** `bin/check_test_budget` only
   enforces a *relative* factor (1.3× baseline) plus a soft warning at 90 s.
   The baseline was recorded 2026-08-13 and the suite has drifted over
   target since; nothing forces trimming.
3. **Debug logging is on during tests.** Every test run emits
   `[debug] MagicMountain::Model::* _saveTable ...` lines and
   `Secrets (1): f4b65...` — noisy, and **secret material appears in log
   output**. No `MM_LOG_LEVEL` suppression is configured for tests.
4. **Slowest tests are the ones most likely to be brittle**: `session_cap.t`
   (10.9 s) and `bot_simulate.t` (7.4 s) together are 18% of suite time.
5. **Coverage theater risk**: an 85% statement-coverage gate is enforced, but
   statement coverage says nothing about whether assertions catch behavior
   regressions (see chunk 02 audit).
6. **Repo dormant since 2026-10-18** — the last ~7 weeks of work happened
   outside git (untracked `arch-violations.md`, `.arch-review/`,
   `howto-deligate.md`, `scan_instructions.txt` at root).

## Cross-references

- Test suite detail map: `docs/review/02a-test-suite-map.md` (chunk 02)
- Architecture inventory: `docs/review/03a-architecture-map.md` (chunk 03)
- Gameplay/economy facts: `docs/review/04a-gameplay-facts.md` (chunk 04)