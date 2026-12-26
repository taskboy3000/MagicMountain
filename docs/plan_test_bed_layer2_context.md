# Layer 2 Working Context — Test-Bed Confidence

**Purpose:** cold-start handoff for the next session working on Layer 2 of
`docs/plan_test_bed_confidence.md`. Read that plan first; this file is the
verified ground truth and the resume checklist. Captured 2026-12-26;
re-captured after 2.1 landed.

**Git state at capture:** HEAD `c7b2a86` ("Add _self.actions contract test
(Layer 2 item 2.1)"). Working tree clean except untracked scratch
(`.arch-review/`, `.pi/`, `arch-violations.md`, `failed.md`, `fixes.todo`,
`howto-deligate.md`, `scan_instructions.txt`, `todo.md`) — none of it is
Layer-2 work. Layer 1 and Layer 2 item 2.1 are committed and done.

**Status:** 2.1 done (`t/contract_actions.t`, 13 subtests, ~3 s). Next per
the plan's sequencing (2.1 → 2.3 → 2.2 → 2.4): **2.3 — gameplay invariant
suite** (`t/gameplay_invariants.t`). Two findings from 2.1 are filed as
F1/F2 in the plan file's "Follow-ups filed from 2.1" section (user
decision: tests-only commit; both become separate changes):

- **F1** — ARCHITECTURE.md §6 documents a flat `_self.actions` field set
  (`url`/`method`/`data`…) that matches neither the producers nor the
  template. Real shape is `{ label, attrs }`; the contract test pins it.
  §6 rewrite needs `/arch-review`.
- **F2** — `Service::PvP::_rival_actions` emits `attrs.confirm`, but
  `game.js handleAction` reads `btn.dataset.confirm` (`data-confirm`): the
  PvP pressure confirm dialog never fires; a misclick spends scrap.
  One-line fix (`confirm` → `data-confirm`) is a behavior change — flip
  the TODO pin in `t/contract_actions.t` when fixing.

---

## Verified baseline facts (re-confirm if suspicious)

- **Suite:** 83 files, 1,210 tests, ~110 s serial (`MOJO_MODE=test prove -l t`),
  measured 2026-12-26 at HEAD `c7b2a86` (includes `t/contract_actions.t`).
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
- **Random events:** suppressed in test mode unless `MM_EVENTS=1`
  (`Service/RandomEvents.pm draw`). No content file defines a choice event
  yet — choice-state tests must seed `pending_event` via the activity model.

## Code seams Layer 2 targets (verified locations)

### 2.1 `_self.actions` contract — DONE (`t/contract_actions.t`, `c7b2a86`)

Producers (emit `_self`): `Controller::{Account,Idle,Market,Prospecting,
Pvp,Shed,Skills}.pm`. Renderer: `templates/components/action_buttons.html.ep`.
JS consumer: `public/js/game.js` `handleAction` (reads
`data-action-url`/`data-method`/`data-redirect`/`data-confirm`, converts
`data-*` camelCase → snake_case POST body, honors bare `disabled`).
**Real wire shape:** `{ label => non-empty string, attrs => { hashref of
HTML attrs } }` — NOT the flat set §6 documents (see F1). `Controller/Nav.pm`
does NOT emit `_self`; nav uses a separate `action_url`-on-tabs convention —
the test keeps the two contracts distinct. State preconditions (event
choices, pending counter) seed through the activity models' public
accessors. If you touch action producers, run this file first.

### 2.2 Response-shape golden tests — NEXT-ISH (after 2.3)
`/game` JSON assembled in `Controller/Game.pm` via `Service/CharacterView.pm`
(`prospecting_view`, `player_skills`, `shed_items`). Documented top-level
keys: `ok`, `player`, `prospecting`, `market_visit`, `shed`, `season`,
`world_message`, `csrf_token`, `season_opening`, `onboarding_notices`
(ARCHITECTURE.md §6 / old GAME_ARCHITECTURE §13.4). Fragment endpoints under
`Controller::{Home,Shed,Skills,Idle,Crier,Factions,Reference,Account,Result}`.

### 2.3 Gameplay invariant suite — NEXT
Laws to assert live in **ARCHITECTURE.md §7** (14 invariants). Existing
scattered coverage to consolidate (don't duplicate):
`t/model_character_invariants.t`, `t/ap_ownership.t`, `t/pawn_ap_exhaustion.t`.
Economy math owners: `Service/Market.pm` (pricing/settlement),
`Activity/Prospecting.pm` (push/collapse), `Service/PawnCalculator.pm`.
Done-when: one file asserts every law in §7; each assertion has a comment
linking to the law; target <2 s.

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
- **Mutation-prove new contract/invariant tests:** for 2.1 the done-when was
  proven by mutating a producer and watching the test fail for the right
  reason. Do the same for 2.2–2.4 (e.g. drop a documented top-level key;
  perturb an economy number).

## Resume checklist for the next session

1. `git log --oneline -3` — confirm HEAD is `c7b2a86` or later; `git status`
   clean (scratch untracked is fine).
2. Read `docs/plan_test_bed_confidence.md` (Layer 2 = items 2.1–2.4; 2.1
   marked landed; F1/F2 follow-ups listed under Layer 2).
3. Re-run `MOJO_MODE=test prove -l t` to confirm the suite is green before
   adding to it (baseline ~110 s at `c7b2a86`).
4. Start with **2.3** (`t/gameplay_invariants.t`, one assertion per §7 law,
   consolidating `model_character_invariants.t` / `ap_ownership.t` /
   `pawn_ap_exhaustion.t` — don't duplicate). Then 2.2, then 2.4.
5. After each item: `make verify` + affected tests; `make ci-check` before
   push; commit reason-first. Mark the plan item landed (as done for 2.1).