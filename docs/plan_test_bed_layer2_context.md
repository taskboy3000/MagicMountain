# Layer 2 Working Context — Test-Bed Confidence

**Purpose:** cold-start handoff for the next session working on Layer 2 of
`docs/plan_test_bed_confidence.md`. Read that plan first; this file is the
verified ground truth and the resume checklist. Captured 2026-12-26.

**Git state at capture:** HEAD `cbd4e5f` ("Enforce CI gates, make test
budget host-aware, fix doc drift"). Working tree clean except untracked
scratch (`.arch-review/`, `.pi/`, `arch-violations.md`, `failed.md`,
`fixes.todo`, `howto-deligate.md`, `scan_instructions.txt`, `todo.md`) —
none of it is Layer-2 work. Layer 1 is committed and done.

**Progress since capture:** 2.1 landed — `t/contract_actions.t` (13
subtests): all 7 `_self` producers + the separate nav tab contract, with
a mutation check proving the validator rejects required-field removal.
Findings pinned in the file: §6 flat-field-set doc drift and the
`Service::PvP` `attrs.confirm` vs `game.js` `data-confirm` mismatch (the
pvp confirm dialog never fires — fix pending user decision). Next per
the plan's sequencing: **2.3** (gameplay invariant suite).

---

## Verified baseline facts (re-confirm if suspicious)

- **Suite:** 82 files, 1,197 tests, ~95 s serial (`MOJO_MODE=test prove -l t`).
- **Budget gate:** `bin/check_test_budget` — absolute ceiling
  `MM_TEST_BUDGET_CEILING_SECONDS` (default 300, host-independent) +
  baseline-relative x1.3 (local only; skipped when `GITHUB_ACTIONS=true`).
  Baseline `t/.test_budget.yml` = 115 s, host AirshipTau.local, re-recorded
  2026-12-26. The 90 s *target* warning prints until the Layer 3 diet lands —
  informational, not a failure.
- **Coverage (stale, Dec-9 cover_db):** 94.7% stmt / 67.2% branch /
  55.1% condition. Regenerate with `make cover && make report` before
  trusting any coverage claim. `check_coverage` (bin/) is a *content* matrix
  (faction × trait), NOT code coverage.
- **CI:** `.github/workflows/test.yml` runs suite (+budget), walkthrough,
  `make perlcritic`, `make verify`. First real CI exercise of the new steps
  happens on next push — watch it.
- **Test reactor:** `t/lib/TestEnv.pm` forces `Mojo::Reactor::Poll`,
  `MOJO_MODE=test`, `MM_LOG_LEVEL=warn`, `MM_RAND_SEED=42`. Don't fight these.

## Code seams Layer 2 targets (verified locations)

### 2.1 `_self.actions` contract
Producers (emit `_self`): `Controller::{Account,Idle,Market,Prospecting,
Pvp,Shed,Skills}.pm`. Renderer: `templates/components/action_buttons.html.ep`.
Documented field set: `url`, `method`, `label` (required); `id`, `class`,
`confirm`, `redirect`, `disabled`, `data` (optional) — see ARCHITECTURE.md §6.
**Note:** `Controller/Nav.pm` does NOT emit `_self`; nav uses a separate
`action_url`-on-tabs convention (ARCHITECTURE.md §6 "Nav tab contract"). Keep
the two contracts distinct in the test.
Existing partial coverage: `t/controller_web.t` (prospecting/market only).

### 2.2 Response-shape golden tests
`/game` JSON assembled in `Controller/Game.pm` via `Service/CharacterView.pm`
(`prospecting_view`, `player_skills`, `shed_items`). Documented top-level
keys: `ok`, `player`, `prospecting`, `market_visit`, `shed`, `season`,
`world_message`, `csrf_token`, `season_opening`, `onboarding_notices`
(ARCHITECTURE.md §6 / old GAME_ARCHITECTURE §13.4). Fragment endpoints under
`Controller::{Home,Shed,Skills,Idle,Crier,Factions,Reference,Account,Result}`.

### 2.3 Gameplay invariant suite
Laws to assert live in **ARCHITECTURE.md §7** (14 invariants). Existing
scattered coverage to consolidate (don't duplicate):
`t/model_character_invariants.t`, `t/ap_ownership.t`, `t/pawn_ap_exhaustion.t`.
Economy math owners: `Service/Market.pm` (pricing/settlement),
`Activity/Prospecting.pm` (push/collapse), `Service/PawnCalculator.pm`.

### 2.4 Sim-vs-prod parity
`perl -Ilib script/mountain simulate` options: `--count --days --seed
--output --profile --profile-weights --counter-offers --multi-item --pvp`.
RNG is seeded (`MM_RAND_SEED`, per-run `--seed`). The bug class to prevent:
sims measuring a different economy than production (P2.1 fixed AP 15→20 in
sims). Parity test should drive `Command::simulate` in a tempdir and compare
the transcript event stream / AP economy against the HTTP path.
Batch sim tooling for balance (not parity): `bin/run_sims`, `bin/analyze`.

## Constraints carried forward

- **Contracts test public seams only.** P4.3 (ban `_`-method / `->table`
  access from tests) is what makes Layer-2 tests survive refactors — do 2.x
  against public APIs, and land 3.3 to enforce it.
- **Plan-file convention:** `docs/plan_*.md` is deleted once fully
  implemented. This file and the plan both go when Layer 2+3 are done.
- **Commit discipline:** reason-first message, group related changes, review
  before commit. `make ci-check` before push.
- **Reproduce before fixing:** any Layer-2 test that fails must be proven to
  fail for the right reason before it's "fixed".

## Resume checklist for the next session

1. `git log --oneline -3` — confirm HEAD is `cbd4e5f` or later; `git status`
   clean (scratch untracked is fine).
2. Read `docs/plan_test_bed_confidence.md` (Layer 2 = items 2.1–2.4).
3. Re-run `MOJO_MODE=test prove -l t` to confirm the suite is green before
   adding to it (baseline ~95 s).
4. Start with **2.1** (`t/contract_actions.t`, table-driven over the 7
   `_self` producers) — highest leverage, no new prod code needed.
5. After each item: `make verify` + affected tests; commit reason-first.