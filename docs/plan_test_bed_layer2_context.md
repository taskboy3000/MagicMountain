# Layer 2 Working Context — Test-Bed Confidence

**Purpose:** cold-start handoff for the next session working on Layer 2 of
`docs/plan_test_bed_confidence.md`. Read that plan first; this file is the
verified ground truth and the resume checklist. Captured 2026-12-26;
re-captured after 2.3 landed.

**Git state at capture:** HEAD `7dae6a3` ("Add gameplay invariant suite
(Layer 2 item 2.3)"). Working tree clean except untracked scratch
(`.arch-review/`, `.pi/`, `arch-violations.md`, `failed.md`, `fixes.todo`,
`howto-deligate.md`, `scan_instructions.txt`, `todo.md`) — none of it is
Layer-2 work. Layer 1 and Layer 2 items 2.1 and 2.3 are committed and done.

**Status:** 2.1 done (`t/contract_actions.t`, 13 subtests, ~3 s) and 2.3
done (`t/gameplay_invariants.t`, 23 subtests, ~2 s, committed as "Add
gameplay invariant suite (Layer 2 item 2.3)"). Next per the plan's sequencing
(2.1 → 2.3 → 2.2 → 2.4): **2.2 — response-shape golden tests**, then 2.4.
Four findings are filed as F1–F4 in the plan file's follow-up sections
(user decision pattern: tests pin real behavior; doc/code rewrites become
separate changes):

- **F1** — ARCHITECTURE.md §6 documents a flat `_self.actions` field set
  (`url`/`method`/`data`…) that matches neither the producers nor the
  template. Real shape is `{ label, attrs }`; the contract test pins it.
  §6 rewrite needs `/arch-review`.
- **F2** — `Service::PvP::_rival_actions` emits `attrs.confirm`, but
  `game.js handleAction` reads `btn.dataset.confirm` (`data-confirm`): the
  PvP pressure confirm dialog never fires; a misclick spends scrap.
  One-line fix (`confirm` → `data-confirm`) is a behavior change — flip
  the TODO pin in `t/contract_actions.t` when fixing.
- **F3** — §7.12 says bot events go to a separate `transcript_bots.jsonl`;
  no such code path exists and GAME_MECHANICS.md requires the opposite
  (all events, bots included, in the one main transcript). The law-12
  subtest in `t/gameplay_invariants.t` pins the real behavior; the §7.12
  clause needs a rewrite pending user decision.
- **F4** — Law 7 says exact `decayed_value` is "server-only, never
  rendered", but `Controller/Shed.pm` carries it in the `/shed` JSON
  (documented in TUNING.md:107 as intentional — bots read it) and the
  ledger fragment renders it through `artifact_value_label` tiers. The
  law-7 subtest pins the actual contract; §7.7 wording needs a rewrite
  pending user decision.

---

## Verified baseline facts (re-confirm if suspicious)

- **Suite:** 84 files, 1,233 tests, ~100 s serial (`MOJO_MODE=test prove -l t`),
  measured 2026-12-26 at HEAD `7dae6a3` (includes `t/contract_actions.t`
  and `t/gameplay_invariants.t`).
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

### 2.2 Response-shape golden tests — NEXT
`/game` JSON assembled in `Controller/Game.pm` via `Service/CharacterView.pm`
(`prospecting_view`, `player_skills`, `shed_items`). Documented top-level
keys: `ok`, `player`, `prospecting`, `market_visit`, `shed`, `season`,
`world_message`, `csrf_token`, `season_opening`, `onboarding_notices`
(ARCHITECTURE.md §6 / old GAME_ARCHITECTURE §13.4). Fragment endpoints under
`Controller::{Home,Shed,Skills,Idle,Crier,Factions,Reference,Account,Result}`.

### 2.3 Gameplay invariant suite — DONE (2026-12-26, `t/gameplay_invariants.t`)
23 subtests, ~2 s, all 14 §7 laws asserted through production entry points,
each subtest commented with its law. Consolidation resolved as: the three
scattered files keep their non-law coverage (model-layer validation, the
P2.1 AP-ownership gate, pawn exhaustion flow); the new file asserts the laws
themselves — nothing duplicated, nothing deleted. Mutation-proved (score
award dropped / saturation floor two-way / clearance 0.25→0.50 → each
failed exactly its law subtest). Gotchas learned the hard way, for whoever
extends the file:

- A bare `Test::Mojo->new($app)` lacks TestEnv's Accept-header hook —
  without it `respond_to` can't negotiate JSON clauses and POST /sessions
  answers 204. Use the file's `_mojo_on` helper for second agents.
- CSRF tokens ride on 200 activity responses but NOT on errors (409s) —
  a stale `_csrf()` read after a failed subtest hands back `''` and the
  next write 302s. `_refresh_csrf` re-logs in (idempotent) to recover.
- `Model::setCol` returns the VALUE, not `$self` — no `->setCol(...)->save`
  chains.
- Activity rows are shared in-memory (`$app->activities->table`), so direct
  model mutation between HTTP calls is visible to the next request — that's
  the established forcing pattern (`t/activity_prospecting.t`).
- `/idle` answers 204 while an activity is in flight (legitimate "busy",
  not an onboarding gate) — clear `pending_activity_id` before route-sweep
  assertions.
- Bot login needs the `X-Bot-Service-Token` header (config
  `bot_service_token`); a bot char without it gets 403.
- Zero-influence faction_state trips an uninitialized-leader warning in
  `Crier.pm:97` — fixture gives syndicate influence 5.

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

1. `git log --oneline -3` — confirm HEAD is at or past "Add gameplay
   invariant suite (Layer 2 item 2.3)"; `git status` clean (scratch
   untracked is fine).
2. Read `docs/plan_test_bed_confidence.md` (Layer 2 = items 2.1–2.4; 2.1
   and 2.3 marked landed; F1–F4 follow-ups listed under Layer 2).
3. Re-run `MOJO_MODE=test prove -l t` to confirm the suite is green before
   adding to it (baseline: 84 files / 1,233 tests / ~100 s at `7dae6a3`).
4. Start with **2.2** (response-shape golden tests: top-level key sets of
   `/game` and the fragment endpoints; done-when: dropping or renaming a
   documented top-level key fails CI). Mutation-prove per the constraint
   below (drop a documented key, watch the golden test fail). Then 2.4.
5. After each item: `make verify` + affected tests; `make ci-check` before
   push; commit reason-first. Mark the plan item landed (as done for 2.1
   and 2.3).