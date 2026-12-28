# Plan — Test-Bed Confidence for Gameplay Changes

**Status:** approved direction 2026-12-26; Layer 1, and Layer 2 (2.1
`c7b2a86`, 2.3 `7dae6a3`, 2.2 + 2.4 `c23a8a2`) done; **Layer 3 COMPLETE** —
**3.1 done 2026-12-27** (TestWorld builder landed, 25 web-test files
migrated, `season_end_web.t` placeholder deleted), **3.3 done 2026-12-27**
(internals gate landed `ebcaadb` + burn-down `2badd36`; the pinned exception
ledger carries the remaining seam-heavy backlog), **3.2 done 2026-12-27**
(redundancy clusters merged: 86 files / 1,461 tests → 71 files / 1,398
tests; six commits `607f2c7`…`8ad50b3`), and **3.4 done 2026-12-27**
(`7225114`: `bin/mutation_check` + `t/mutation_catalog.yml`, 13/13 mutations
caught, three survivor gaps fixed, regression-test rule in AGENTS.md). Suite
green: 71 files / 1,405 tests. Remaining: F1–F5 follow-ups need user
decisions; this file is deleted per the plan-file convention once those
land.
**Goal:** make gameplay adjustments (D1 push-loop tension, D2 negotiation
reachability, future balance work) safe: a fast test bed, contract coverage
on the interfaces gameplay changes touch, and a suite that survives refactors.
**Resume here:** `docs/plan_test_bed_layer3_context.md` — verified ground
truth (git state, suite baseline, fixture/internals counts, gotchas) and the
step-by-step resume checklist (all of Layer 3 done 2026-12-27; close-out =
F1–F5 user decisions, then delete the plan files).

Evidence base: `docs/review/ACTION_ITEMS.md` (P4.x, P5.x) and
`docs/review/02b-test-suite-synthesis.md`. Facts below re-verified 2026-12-26:
82 test files / 1,197 tests / ~95 s serial; coverage 94.7% stmt / 67.2% branch /
55.1% condition (stale Dec-9 cover_db); budget baseline 115 s (re-recorded
2026-12-26, host AirshipTau.local).

## Layer 1 — DONE (2026-12-26)

- [x] **P5.1 — CI enforces what the docs claim.** `.github/workflows/test.yml`
  now runs the suite (+ budget gate), walkthrough, `make perlcritic`, and
  `make verify`. Suite runs once; budget marker touched before prove.
- [x] **P4.5 — Budget gate made real + host-aware.**
  `bin/check_test_budget`: absolute ceiling (`MM_TEST_BUDGET_CEILING_SECONDS`,
  default 300, host-independent — only trips on catastrophic growth) plus the
  baseline-relative gate (x1.3), which is **skipped on CI**
  (`GITHUB_ACTIONS=true`) because the committed baseline was recorded on a
  developer machine. Baseline re-recorded with hostname
  (`t/.test_budget.yml`). All three modes tested (local pass / CI skip /
  ceiling fail).
- [x] **P5.3 — Doc drift fixed.** POD: session_timeout 60→30,
  default_action_points 15→20, default_daily_turns description corrected.
  TUNING.md: skill costs 10/25/50 → 100/250/500/1000 (skills.yml is
  authoritative); `maintenance_window_minutes` marked reserved-not-runtime;
  all line-number pointers replaced with method names; prospecting skill
  levels corrected (off-by-one vs `_apply_defaults`); standing weight
  coefficient 0.5 → 0.25 (cap 10); standing-delta ladder now matches
  `settle_sale` (match +2 / over-soft +1, counter +1, settle +0, evolved +1,
  2nd+ +1, 4th+ +1); §7 points at `Model::ShedItem::apply_daily_decay`
  (ShedManager.pm never existed); milestone thresholds corrected (10/25/63,
  loop caps at 100); collapse note now includes the `collapse_chance_mult`
  season modifier.

## Layer 2 — Contract tests (the core ask)

Gameplay adjustments flow through a known set of seams. Each gets a contract
test that fails when the *interface* changes, independent of implementation.
Contracts test public seams only (pairs with P4.3 below).

- [x] **2.1 — `_self.actions` contract test.** Every view-state endpoint
  (prospecting, market, shed, skills, idle, account, pawn, pvp, home, nav)
  returns `_self.actions` with the documented field set (`url`, `method`,
  `label` required; `id`, `class`, `confirm`, `redirect`, `disabled`, `data`
  optional and correctly typed). Table-driven, one new file
  (`t/contract_actions.t`). This is the most load-bearing client contract —
  JS and bots both consume it. Partial coverage exists today only for
  prospecting/market in `t/controller_web.t`.
  *Done when:* every view-state endpoint is asserted; removing a required
  field fails the test.
  *Landed 2026-12-26:* `t/contract_actions.t` (13 subtests, ~3 s). Pins the
  **actual** wire shape — `{ label, attrs }` — verified against all 7
  producers, `action_buttons.html.ep`, and `game.js handleAction`; covers
  idle, prospecting (scan + event-choice), market (negotiating + pending
  counter), shed, skills (disabled + affordable), account, pvp (disabled +
  affordable), and the separate nav tab contract (no `_self`; tab
  `action_url`). A JSON round-trip mutation subtest proves the validator
  rejects removals (done-when proven; also verified end-to-end by mutating
  a producer). Two findings, filed as follow-ups F1/F2 below per user
  decision (tests-only commit): (1) ARCHITECTURE.md §6's flat field set
  (`url`/`method`/`data`) is doc drift — the test pins the real shape and
  negatively asserts no flat keys; (2) `Service::PvP` emits `attrs.confirm`
  but `game.js` reads `btn.dataset.confirm` (`data-confirm`), so the pvp
  confirm dialog never fires — latent bug, TODO-pinned in the test, fix
  pending user decision.
- [x] **2.2 — Response-shape golden tests.** Assert the top-level key set of
  `/game` and the fragment endpoints is stable (`ok`, `player`,
  `prospecting`, `market_visit`, `shed`, `season`, ...). Snapshot-style
  assertions; catch accidental field drops during refactors.
  *Done when:* dropping or renaming a documented top-level key fails CI.
  *Landed 2026-12-26:* `t/contract_response_shape.t` (13 subtests, ~4 s).
  Pins the top-level key set of `/game` (authenticated 200 + the anonymous
  401 error shape) and every fragment endpoint the plan names
  (`Controller::{Home,Shed,Skills,Idle,Crier,Factions,Reference,Account,
  Result}`), plus the activity views (`/prospecting`, `/market`: 204 while
  idle, golden key set in flight). Two nested goldens ride along with the
  client contract cited at each assertion: `/game` `player`+`season`
  (the JS status strip and Bot::Routine read them by name) and `/shed`
  item keys (the bot sell/pawn policies read raw `decayed_value`/
  `original_value`/`banned` off the JSON — TUNING.md). `/game`'s JSON
  branch needs an explicit `Accept: application/json` — `respond_to`
  negotiates HTML otherwise — so the test sends it, like every real client
  (game.js `api()`, Bot::Agent). Mutation-proved: dropping `world_message`
  (top-level) and `scrap` (nested `player`) from the `/game` producer each
  failed exactly their golden. Doc finding filed as F5 below (the response
  shape is documented nowhere; the test file is the source of truth).
- [x] **2.3 — Gameplay invariant suite.** Consolidate the gameplay-relevant
  laws into one `t/gameplay_invariants.t` (<2 s): score never decreases;
  collapse = zero salvage; AP deducted at begin is non-refundable; PvP
  pressure clamps are one-way downward; saturation floor respected; one
  evolution per artifact. Some exist scattered (`model_character_invariants.t`,
  `ap_ownership.t`); consolidate, don't duplicate. When rebalancing, these
  distinguish "broke a law" from "moved a number".
  *Done when:* one file asserts every law in ARCHITECTURE.md §7; each
  assertion has a comment linking to the law.
  *Landed 2026-12-26:* `t/gameplay_invariants.t` (23 subtests, ~2 s). All
  14 §7 laws asserted through production entry points (HTTP routes, the
  maintenance callback, `SeasonFinalizer`), each subtest commented with its
  law. The three scattered files keep their non-law coverage (model-layer
  validation units, the P2.1 AP-ownership gate, pawn exhaustion flow) — the
  new file asserts the laws themselves, not their setup. Mutation-proved
  three ways: dropping the sale score award, making the saturation floor
  two-way, and changing the clearance rate 0.25→0.50 each failed exactly
  the one law subtest they violated. Two doc-drift findings filed as F3/F4
  below (tests pin real behavior; §7 rewrites pending user decision).
- [x] **2.4 — Sim-vs-prod parity check.** Run `Command::simulate` for N days
  in a tempdir; assert the transcript event stream matches a seeded
  expectation (or at minimum: no errors, all choice events resolve, AP
  economy matches config). Permanently catches the "sims measured a
  different economy than production" bug class (fixed in P2.1: sims used AP
  15 vs production 20 — the same divergence could reappear silently).
  *Done when:* a parity test fails if simulate's AP economy or event
  resolution diverges from the HTTP path.
  *Landed 2026-12-26:* `t/sim_parity.t` (5 subtests, ~5 s). Drives
  `Command::simulate` (2–3 bots, seeded, self-contained profile) and the
  HTTP path (Test::Mojo) against the same production machinery. Pins:
  (1) sim bots are seeded with the config's `default_action_points` —
  captured at the `SeasonFinalizer` boundary, because the finalizer deletes
  the season's characters at the end of every sim run (the P2.1 regression
  gate); (2) no sim event reports AP above the config cap and every
  `ap_cost` stamp is non-negative; (3) the HTTP prospecting flow's event
  vocabulary (`artifact_start`/`push`/`stop`/`shed_entry`) is a subset of
  the sim's, with the begin event's AP == cap − transitions cost and
  `ap_cost` taken from the transitions table; (4) a seeded choice event
  resolves through the HTTP path and lands in the transcript as
  `event_choice` (events are suppressed in test mode and no content file
  defines a choice event yet, so the seeding is the established forcing
  pattern); (5) the production maintenance callback — the same one simulate
  invokes between bot days — resets AP to the character's cap, proven with
  a character whose AP deliberately differs from the config default (the
  reset follows the character, not a hardcoded number). Mutation-proved
  twice: reintroducing the literal-15 sim AP failed exactly the P2.1 gate
  (got 15, expected 20); making prospecting `begin` not deduct AP failed
  exactly the two HTTP-side AP assertions (got 21, expected 19).

### Follow-ups filed from 2.1 (2026-12-26)

User decision 2026-12-26: 2.1 ships tests-only; the two findings below
become separate changes.

- [ ] **F1 — ARCHITECTURE.md §6 rewrite to the real action shape.** §6
  documents a flat `_self.actions` field set (`url`, `method`, `label`
  required; `id`, `class`, `confirm`, `redirect`, `disabled`, `data`
  optional) that no producer, `action_buttons.html.ep`, or `game.js`
  uses. The real contract is `{ label, attrs }`, attrs carrying
  `data-action-url`, `data-method`, `data-*` body params (camelCase →
  snake_case), `data-redirect`, bare `disabled`, `id`/`class`.
  `t/contract_actions.t` pins the real shape (including negative
  assertions against the flat keys). Rewrite §6, then `/arch-review`
  (architecture doc).
- [ ] **F2 — PvP confirm dialog never fires.** `Service::PvP`
  `_rival_actions` emits `attrs.confirm`, but `game.js handleAction`
  reads `btn.dataset.confirm` (the `data-confirm` attribute); a bare
  `confirm` HTML attribute is never read, so pressure actions execute
  with no confirmation — a misclick spends scrap. Fix: rename the key to
  `data-confirm` in `Service/Pvp.pm` (one line; behavior change: the
  dialog starts firing, which was the original intent), and flip the
  TODO pin in `t/contract_actions.t` to assert `data-confirm`.

### Follow-ups filed from 2.3 (2026-12-26)

Both are §7 wording drift found while writing the invariant suite. The
test pins the real behavior with a TODO comment; the §7 rewrite is a
separate change needing `/arch-review` (same pattern as F1).

- [ ] **F3 — §7.12 bot-transcript clause contradicts the code.** §7.12
  says bot events go to a separate `transcript_bots.jsonl`, but no such
  code path exists in `lib/` and GAME_MECHANICS.md says the opposite:
  bot events MUST go to the one main transcript (per-player metrics;
  `transcript_cb` was removed from MagicMountain.pm — only
  `Command/simulate.pm:220` still sets it). `t/gameplay_invariants.t`
  asserts the real behavior (all events, `is_bot=1` included, in the
  main transcript; exactly one transcript file). Rewrite the §7.12
  clause to match GAME_MECHANICS.md.
- [ ] **F4 — §7.7 "never rendered" vs the /shed JSON passthrough.** Law 7
  says the exact `decayed_value` is "server-only, never rendered", but
  `Controller/Shed.pm:77` includes it in the `/shed` JSON and
  `templates/components/salvage_ledger.html.ep:18` renders `current_value`
  through `artifact_value_label` (tier labels, not the raw number).
  TUNING.md:107 documents the JSON passthrough as intentional ("Bots read
  the raw `decayed_value` off `/shed` instead"). The law-7 subtest pins
  the actual contract: player UI sees ranges/labels; the exact number is
  API data for the bot economy. Reword §7.7 to say "never rendered to
  players; carried in the /shed JSON for bots" (or whatever the
  arch-review decides).

### Follow-ups filed from 2.2 (2026-12-26)

- [ ] **F5 — response shapes are documented nowhere.** The 2.2 goldens pin
  the top-level key sets of `/game` and every fragment endpoint, but no doc
  describes them: the old GAME_ARCHITECTURE.md §13.4 (removed in the
  ARCHITECTURE.md split) was the only place these shapes existed, and
  ARCHITECTURE.md §3's boundary table says who *produces* the shapes but not
  what they *are*. The test file (`t/contract_response_shape.t`, with the
  client contract cited at each nested golden) is currently the source of
  truth. Either add a short response-shape section to ARCHITECTURE.md §3
  (or GAME_MECHANICS.md's API surface) pointing at the test as the
  executable contract, or record the decision that the test IS the doc.

## Layer 3 — Suite speed & hygiene (enables confidence)

- [x] **3.1 — P4.1 `TestWorld` shared fixture builder.** One builder
  (app + account + character + season) replacing the tempdir/login
  boilerplate in 15+ web tests. 71/76 files boot a full app in a tempdir;
  per-file fixed cost dominates runtime. Speed win + maintenance win.
  *Done when:* no web test hand-rolls app/account/character/season setup.
  **Done 2026-12-27.** Builder: `t/lib/TestWorld.pm` + `t/test_world.t`
  regression test (34 assertions). Options: `username`, `season` (any
  columns merged over defaults), `char` (score/scrap/ap/ap_max/onboarding/
  is_bot/bot_profile_id/`cols`), `shed_items`/`shed`, `rival`, `no_login`,
  `no_season`, `no_char`, `bot_login`, `t2`; plus `TestWorld->mojo_on($app)`
  for a second agent. 25 web-test files migrated: sim_parity,
  gameplay_invariants, contract_response_shape, contract_actions, game_web,
  home_web, nav_web, fragment_web, controller_web, market_show_web,
  reference_web, stand_pat_web, leaderboard, faction_stars, player_web,
  prospecting_web, shed_web, skills_web, advisories_suggestion,
  pawn_broker_view, result_web, market_visit_web, season_recap,
  pawn_ap_exhaustion, pawn_controller. Suite green: 86 files / 1,283 tests.
  **Scope decisions (user, 2026-12-27):** (a) `season_end_web.t` deleted —
  it was a placeholder whose only subtest was commented out (the
  season/end route is CLI-only; `t/end_season.t` covers the CLI path);
  (b) `ap_ownership.t` left as-is — its `TestCharacter` stub is an
  accepted unit-test seam, not hand-rolled setup; (c) session/auth files
  (`session*.t`, `pvp_web.t`, `init.t`, `skill_training.t`,
  `create_season.t`) are out of scope — they test anonymous/session/
  season-auto-creation paths, not the full account/character/season
  fixture. Full option surface + migration gotchas are recorded in
  `docs/plan_test_bed_layer3_context.md` §3.1.
- [x] **3.2 — P4.2 merge redundancy clusters.** Season lifecycle 7 files →
  2–3; market visit 5 → 2–3; sessions/auth 5 + boilerplate → 2–3;
  shed/decay 4 → 2; bot maintenance/rollover 5 → 2. Fewer files, same
  coverage, faster suite.
  *Done when:* each cluster is within its target count with no coverage loss.
  *Done 2026-12-27* (six commits `607f2c7`…`8ad50b3`): suite 86 files /
  1,461 tests / ~113 s → **71 files / 1,398 tests / ~103 s**. Every absorbed
  subtest moved verbatim (labels kept); coverage verified per cluster by TAP
  label comparison — season lifecycle leaves 50 = 50 exact; recap deltas were
  RNG-data variants the assertions already tolerate (event count varies 1–2
  by design). Clusters and hosts:
  - **Season lifecycle (7 → 2):** `season_lifecycle.t` (Test2::V0) absorbs
    `end_season.t`, `season_numbering.t`, `create_season.t`,
    `startup_catchup_helpers.t` as subtests with per-subtest tempdir worlds;
    `season_recap.t` absorbs `service_season_recap.t` (fake-based service
    unit ahead of the web flow).
  - **Market visit (5 → 3):** `market_visit_web.t` absorbs `market_show_web.t`
    (P1.1 GET-must-not-mutate) and `stand_pat_web.t` verbatim, via a new
    `setup_defense` helper (the absorbed worlds use a defense_item shed; the
    host's uses thermal). `market_visit.t` (activity unit) and
    `market_dynamics.t` (Service::Market pricing) stay — different seams.
  - **Sessions/auth (3 → 1):** `session.t` absorbs `session_fragment.t`
    (block-scoped second app, so the main section's account state is
    untouched) and `session_cap.t` (moved-in `make_app` helper; each subtest
    builds its own app).
  - **Shed/decay (4 → 2):** `shed.t` absorbs `model_shed_item.t` (CRUD
    against a tempdir state file — the model tolerates a missing file, so the
    old `write_file('{}')` seed is gone) and `decay.t` (14 pure-decay-math
    subtests; its `make_item` renamed `make_decay_item` to avoid colliding
    with the controller-unit helper; duplicate `$D` deduped). `shed_web.t`
    stays (web route seam).
  - **Bot maintenance/rollover (8 → 4, re-triaged — see below):**
    `bot_maintenance.t` absorbs `command_advance_day.t` (own world; the host
    config's bots count 1 is inert there — no bot characters, so the
    bot-turn subprocess exits 0 either way) and `maintenance_callback.t`
    (all-8-steps + auto season-end). `maintenance.t` absorbs
    `maintenance_backup.t` (StubApp + `maintenance_for`) and
    `maintenance_window_deadline.t` (last section; own real-app world with
    the hung-listener fork + END-block reaper). `bot_turn.t` and
    `bot_window_fence.t` stay separate: CLI-command and HTTP-fence seams
    versus the maintenance-timer seam.
  **Re-triage note (user decision 2026-12-27):** the plan's original
  "bot maintenance/rollover 5 → 2" counted files from the planning phase;
  the context file re-verified 8 on disk and the merge re-triaged to 8 → 4
  (bot_turn/bot_window_fence kept separate on seam grounds). The other four
  clusters landed within their original targets.
  Gates per cluster and overall: full suite green, `t/architecture.t`
  internals gate green (ledger unchanged — no merged file added a private
  ref or `->table` mutation), perlcritic + perltidy clean, `make verify`
  green. No committed doc references the deleted files (the `docs/review/`
  hits are dated 2026-12-07 audit snapshots).
- [x] **3.3 — P4.3 ban internals access in tests.** ~90 call sites reach
  private `_` methods; ~25 touch `->table` (AGENTS.md forbids both). Migrate
  to public API or delete with the code they probe; enforce in
  `t/architecture.t`. This is what makes the Layer-2 contract tests survive
  refactors.
  *Done when:* `t/architecture.t` rejects `_`-method and `->table` access
  from `t/` (with a documented exception list that shrinks over time).
  *Done 2026-12-27* (`ebcaadb` gate + `2badd36` burn-down): the gate
  landed — it scans
  `t/*.t` + `t/lib/*.pm` for private `_member` refs (`->_\w+`, camelCase
  included) and `->table` mutations (read-only `keys`/`values` iteration
  stays allowed per the AGENTS.md batch pattern), with a per-file pinned
  exception ledger: new violations in an excepted file fail too, so the
  ledger only shrinks. Re-verified inventory is 95 private refs across 11
  files + 21 `->table` mutations (the model-layer tests `model.t`/
  `model_save_table_edit.t` own their table by design — pinned, like the
  lib-side Model.pm exemption). Mechanical wins migrated now: `shed.t`
  `make_item` uses public `create()` (the `table->{x}` seed was vestigial);
  `market_dynamics.t` + `market_visit.t` call the public
  `rules->dynamic_multiplier`/`faction_by_id`/`loyalty_bonus` instead of
  Activity::MarketVisit's thin private delegations (whose own comment says
  the rule lives in the service). Further burned down (`2badd36`): the
  `_saveTable` batch calls → public `save_table` (`bot_routine.t` 1,
  `service_pvp.t` 2) and the `_rollover` probes → public
  `force_close_window` (`bot_window_fence.t` 2, `maintenance.t` 1 — the
  production watchdog path that calls `_rollover` when no bot pids are in
  flight). Remaining backlog stays pinned for burn-down:
  `service_random_events.t` 42 (`_load` YAML-validation probes, no public
  seam), `dominance_finds.t` 18 (`_finds_summary`; public seam via
  `calculate_climate`), `activity_prospecting.t` 17 (`_find_spec`/
  `_apply_defaults`/`_specs` oracles), `market_visit.t` 3 (`_pick_reaction`,
  no public seam), `shed.t` 1 (`_item_view`; public seam is the `/shed`
  route). The done-when is met: the gate rejects new internals access and
  the pinned ledger only shrinks. The remaining seam-heavy backlog (some
  would need new public lib APIs + `/arch-review`) is deferred follow-up
  burn-down, not a blocker. Suite green: 86 files / 1,461 tests.
- [x] **3.4 — P4.4 behavior gates over statement coverage.** Mutation
  sampling on core economy modules (PawnCalculator, `Service::Market`
  pricing, Prospecting push math); CI-enforced rule that every historical
  bug gets a regression test. Statement coverage stays as a floor, not the
  proof.
  *Done when:* a seeded mutation in an economy module is caught by the suite.
  *Done 2026-12-27* (`7225114`): `bin/mutation_check` + `t/mutation_catalog.yml`
  (13 mutations across the three modules, each paired with the tests that must
  fail); `make mutate` is the gate — deliberately NOT in `ci-check` (user
  decision: pre-push/pre-economy-change gate, like `bin/run_sims`). First run
  10/13 caught; the three survivors were real gaps, now fixed:
  `apply_smuggling` had no direct test (floor-removal invisible → unit tests
  in `t/pawn_calculator.t`), `stand_pat_chance`'s 0.85 cap unobserved (→
  formula + cap subtest in `t/market_dynamics.t`), and the Prospecting
  collapse 1.0 cap proved to be an **equivalent mutant** (`rand() < chance`
  collapses deterministically for any chance ≥ 1.0 — no test can observe the
  cap; documented as excluded in the catalog) — replaced with the season
  `collapse_chance_mult` probe (a documented TUNING.md knob with zero
  coverage): a seed-calibrated push whose collapse roll lands in the
  (0.0064, 0.064) window flips outcome deterministically when the modifier
  is ignored (`t/activity_prospecting.t`). Final run: **13/13 caught**.
  AGENTS.md gains the regression-test convention (every fixed bug gets a
  regression test; catalog entries alongside economic rule changes;
  equivalent mutants documented, not left as survivors). Determinism note:
  the collapse-roll test calibrates its srand seed at runtime (searches for
  a seed whose second roll lands in the discriminating window), so it holds
  on any perl's rand sequence — `local *CORE::GLOBAL::rand` stubbing does
  NOT intercept pre-compiled bare `rand()` calls (verified on perl 5.32).

## Sequencing

1. **Layer 2 (2.1 → 2.3 → 2.2 → 2.4) — DONE 2026-12-26** (`c7b2a86`,
   `7dae6a3`, 2.2 + 2.4 `c23a8a2`). The contract net is in place for
   D1/D2 gameplay work.
2. **Layer 3 (3.1 → 3.3 → 3.2 → 3.4) — COMPLETE 2026-12-27.** Suite
   hygiene, not a blocker for gameplay work; 3.1 landed first because it
   made every subsequent test edit cheaper, 3.2's merges were cheap once
   TestWorld and the per-subtest world pattern existed, and 3.4 turned the
   Layer-2 mutation-prove discipline into a repeatable gate.
3. When all items land, delete this file per the plan-file convention
   (arch-reviewer: plans are deleted after implementation is committed).
   Remaining before deletion: the F1–F5 follow-ups need user decisions.

## Gameplay workflow this buys

propose → sim-gate with `bin/run_sims` (before/after seeds) → contract +
invariant tests green → `make ci-check`. Sims tell you whether balance moved
as intended; contracts tell you whether you broke an interface; invariants
tell you whether you broke a law.