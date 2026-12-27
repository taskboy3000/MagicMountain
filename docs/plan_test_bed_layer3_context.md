# Layer 3 Working Context — Test-Bed Confidence

**Purpose:** cold-start handoff for the next session working on Layer 3 of
`docs/plan_test_bed_confidence.md`. Read that plan first; this file is the
verified ground truth and the resume checklist. Captured 2026-12-26 after
Layer 2 closed. Supersedes `docs/plan_test_bed_layer2_context.md` (its
still-valid gotchas are carried forward below; that file can be deleted
once this handoff is confirmed working).

**Git state at capture:** HEAD `bd935c6` ("Record Layer-2 commit hashes in
plan status"), on top of `c23a8a2` ("Close Layer 2: response-shape goldens
(2.2) + sim-parity gate (2.4)"). Working tree clean except untracked scratch
(`.arch-review/`, `.pi/`, `arch-violations.md`, `failed.md`, `fixes.todo`,
`howto-deligate.md`, `scan_instructions.txt`, `todo.md`) — none of it is
plan work.

**Status:** Layer 1 and all of Layer 2 are done and committed:
2.1 `c7b2a86` (`t/contract_actions.t`), 2.3 `7dae6a3`
(`t/gameplay_invariants.t`), 2.2 + 2.4 `c23a8a2`
(`t/contract_response_shape.t`, `t/sim_parity.t`). Next per the plan's
sequencing: **Layer 3, 3.1 first** (TestWorld builder — makes every
subsequent test edit cheaper), then 3.3 → 3.2 → 3.4. Five findings are
filed as F1–F5 in the plan file's follow-up sections; all need user
decisions before any doc/code rewrite (pattern: tests pin real behavior;
rewrites become separate changes needing `/arch-review`):

- **F1** — ARCHITECTURE.md §6 documents a flat `_self.actions` field set
  that matches neither the producers nor the template. Real shape is
  `{ label, attrs }`; `t/contract_actions.t` pins it. §6 rewrite needs
  `/arch-review`.
- **F2** — `Service::PvP::_rival_actions` emits `attrs.confirm`, but
  `game.js handleAction` reads `btn.dataset.confirm` (`data-confirm`): the
  PvP pressure confirm dialog never fires. One-line fix is a behavior
  change — flip the TODO pin in `t/contract_actions.t` when fixing.
- **F3** — §7.12 says bot events go to a separate `transcript_bots.jsonl`;
  no such code path exists and GAME_MECHANICS.md requires the opposite.
  `t/gameplay_invariants.t` pins the real behavior.
- **F4** — Law 7 says exact `decayed_value` is "server-only, never
  rendered", but `Controller/Shed.pm` carries it in the `/shed` JSON
  (TUNING.md:107 documents this as intentional — bots read it). The
  law-7 subtest pins the actual contract.
- **F5** — response shapes are documented nowhere: the old
  GAME_ARCHITECTURE.md §13.4 (removed in the ARCHITECTURE.md split) was the
  only place they existed. `t/contract_response_shape.t` (client contract
  cited at each nested golden) is currently the source of truth. Either add
  a response-shape section to ARCHITECTURE.md §3 pointing at the test, or
  record the decision that the test IS the doc.

---

## Verified baseline facts (re-confirm if suspicious)

- **Suite:** 86 files, 1,251 tests, ~126 s serial (`MOJO_MODE=test prove -l t`),
  measured 2026-12-26 at HEAD `bd935c6` (includes `t/contract_response_shape.t`
  ~4 s and `t/sim_parity.t` ~5 s). Host timing varies ~113–126 s.
- **Budget gate:** `bin/check_test_budget` — absolute ceiling
  `MM_TEST_BUDGET_CEILING_SECONDS` (default 300, host-independent) +
  baseline-relative x1.3 (local only; skipped when `GITHUB_ACTIONS=true`).
  Baseline `t/.test_budget.yml` = 115 s, host AirshipTau.local, recorded
  2026-12-26. Current ~126 s is under the 149.5 s local gate. The 90 s
  *target* warning prints until the Layer 3 diet lands — informational,
  not a failure. Layer 3 is exactly when that warning should start
  disappearing (3.1/3.2 remove duplicated per-file app-boot cost).
- **Coverage:** 95.2% stmt / 68.9% branch / 56.3% condition, 96.2% sub,
  88.2% total — measured fresh 2026-12-26 at HEAD `bd935c6`
  (`make cover && make report`; 85%+ required, gate met). `check_coverage`
  (bin/) is a *content* matrix (faction × trait), NOT code coverage.
- **CI:** `.github/workflows/test.yml` runs suite (+budget), walkthrough,
  `make perlcritic`, `make verify`. `make ci-check` was green at
  `c23a8a2` (2026-12-26).
- **Test reactor:** `t/lib/TestEnv.pm` forces `Mojo::Reactor::Poll`,
  `MOJO_MODE=test`, `MM_LOG_LEVEL=warn`, `MM_RAND_SEED=42` in BEGIN blocks.
  `TestEnv->create_app` additionally hooks the UA to add
  `Accept: application/json` to requests with a JSON content type — that
  hook is why bare `Test::Mojo->new($app)` behaves differently (see gotchas).
- **Random events:** suppressed in test mode unless `MM_EVENTS=1`
  (`Service/RandomEvents.pm draw`). No content file defines a choice event
  yet — choice-state tests seed `pending_event` via the activity model
  (pattern in `t/contract_actions.t`, `t/sim_parity.t`).
- **File-scope env convention:** `MM_SKIP_SEASON_CHECK = 1` is set at file
  scope (not `local`) in tests that seed their own worlds — same as
  `t/bot_simulate.t`, `t/end_season.t`, `t/sim_parity.t`.

## Code seams Layer 3 targets (verified counts at HEAD `bd935c6`)

### 3.1 TestWorld shared fixture builder — NEXT

The seam is `t/lib/TestEnv.pm`: `create_app` (46 lines, whole file) plus
the import-time `MM_DATA_DIR` tempdir. Everything else is hand-rolled per
file. Current boilerplate counts (`grep -l` over `t/*.t`):

| Pattern | Files |
|---------|-------|
| `use TestEnv` | 83 of 86 |
| `tempdir` | 66 |
| `Model::Season->new` (season fixture) | 45 |
| `Model::Character->new` (char fixture) | 36 |
| `Model::Account->new` (account fixture) | 34 |
| POST `/sessions` for login | 31 |

A builder (app + account + character + season, optionally shed items and
login) replaces the tempdir/login/fixture boilerplate. Constraints:

- Fixtures stay **model-based in tempdirs** — never `write_file` to
  `*.json` (AGENTS.md test convention). The builder is sugar over the
  existing model calls, not a new persistence path.
- `create()` does not generate an ID — the builder must `save` the account
  before reading `getCol('id')` for `account_id` (AGENTS.md Model section;
  `t/sim_parity.t::_http_world` is a correct reference implementation).
- Season fixture needs a non-empty `faction_state` (syndicate influence 5)
  or `Crier.pm:97` trips an uninitialized-leader warning.
- Done-when: no web test hand-rolls app/account/character/season setup.
  Migrate incrementally — the builder must not break the suite mid-flight;
  each migrated file is a small commit.
- Candidates already written in builder-shape (copy their setup into the
  builder, then point them at it): `t/sim_parity.t::_http_world`,
  `t/contract_response_shape.t`, `t/gameplay_invariants.t::_world`.

### 3.2 Merge redundancy clusters

Plan targets (file lists re-verified at HEAD `bd935c6`; the plan's counts
were from the planning phase — re-triage before merging):

- **Season lifecycle (7 files → 2–3):** `create_season.t`, `end_season.t`,
  `season_end_web.t`, `season_lifecycle.t`, `season_numbering.t`,
  `season_recap.t`, `startup_catchup_helpers.t` (also
  `service_season_recap.t` for the recap half).
- **Market visit (5 → 2–3):** `market_visit.t`, `market_visit_web.t`,
  `market_show_web.t`, `market_dynamics.t`, `stand_pat_web.t`.
- **Sessions/auth (plan said 5; on disk: 3):** `session.t`, `session_cap.t`,
  `session_fragment.t` — plus the 31-file login boilerplate that 3.1's
  builder absorbs.
- **Shed/decay (4 → 2):** `shed.t`, `shed_web.t`, `decay.t`,
  `model_shed_item.t`.
- **Bot maintenance/rollover (plan said 5; on disk: 8):** `bot_maintenance.t`,
  `bot_turn.t`, `bot_window_fence.t`, `command_advance_day.t`,
  `maintenance.t`, `maintenance_backup.t`, `maintenance_callback.t`,
  `maintenance_window_deadline.t`.

Do 3.1 before 3.2: merging files that share a builder is far cheaper than
merging them with hand-rolled setup.

### 3.3 Ban internals access in tests

Current counts (`grep -c` over `t/*.t t/lib/*.pm`):

- **Private `_`-method calls: 86 sites**, concentrated:
  `service_random_events.t` 42, `dominance_finds.t` 18,
  `activity_prospecting.t` 15, `market_visit.t` 8, `market_dynamics.t` 2,
  `shed.t` 1. (Grep pattern `\->_[a-z_]+\(` — re-verify when starting.)
- **`->table` accesses: 33 sites**, but most are legitimate: `model.t` 16
  and `model_save_table_edit.t` 5 test the model layer itself (the batch
  pattern), `architecture.t` 6 is the gate. Real hygiene targets in
  behavior tests: `service_pvp.t` 2, `shed.t` 1, `season_end_web.t` 1,
  `end_season.t` 1, `decay.t` 1.

`t/architecture.t` currently gates **lib/** only (Activity→transcript,
Controller→`->row`, template mutations, table-mutation/`_saveTable`
model-internal). 3.3 extends it to `t/`: reject `_`-method and mutating
`->table` access from `t/`, with a documented exception list that shrinks
over time. AGENTS.md distinction to encode: **read-only iteration**
(`keys %{ $model->table }` for batch loops) is allowed; mutating cells or
calling `_saveTable` is not. Migration rule: move to a public API, or
delete the probe along with the code it probes — a test reaching into
internals is usually testing the wrong seam.

### 3.4 Behavior gates over statement coverage

Mutation sampling on the core economy modules: `MagicMountain::Service::PawnCalculator`
(see `t/pawn_calculator.t`), `MagicMountain::Service::Market` pricing (see
`t/market_dynamics.t`), `MagicMountain::Activity::Prospecting` push math
(see `t/activity_prospecting.t`). The mutation-prove discipline is already
established in Layer 2 (2.2/2.3/2.4 each mutation-proved against a
reintroduced historical bug) — 3.4 makes it a CI-enforced habit: every
historical bug gets a regression test. Statement coverage (95.2%) stays as
a floor, not the proof.

## Gotchas carried forward (Layer 2, learned the hard way)

From `t/gameplay_invariants.t` / `t/contract_actions.t` /
`t/contract_response_shape.t` / `t/sim_parity.t` — all still live:

- A bare `Test::Mojo->new($app)` lacks TestEnv's Accept-header hook —
  without it `respond_to` can't negotiate JSON clauses and POST /sessions
  answers 204. Use the file's `_mojo_on` helper (gameplay_invariants.t) or
  `TestEnv->create_app` for second agents.
- `/game` JSON needs an explicit `Accept: application/json` — `respond_to`
  negotiates HTML otherwise (2.2: the test sends it like every real client).
- CSRF tokens ride on 200 activity responses but NOT on errors (409s) and
  often not on views/204s — capture the token at login (it's stable per
  session); a stale/empty token makes writes 302 to /login (not 401).
  `_refresh_csrf` (gameplay_invariants.t) re-logs in idempotently to recover.
- `Model::setCol` returns the VALUE, not `$self` — no
  `->setCol(...)->save` chains.
- Activity rows are shared in-memory (`$app->activities->table`), so direct
  model mutation between HTTP calls is visible to the next request — the
  established forcing pattern for event/choice state.
- `/idle` answers 204 while an activity is in flight (legitimate "busy",
  not an onboarding gate) — clear `pending_activity_id` before route-sweep
  assertions.
- Bot login needs the `X-Bot-Service-Token` header (config
  `bot_service_token`); a bot char without it gets 403 ("Bot account").
- Zero-influence faction_state trips an uninitialized-leader warning in
  `Crier.pm:97` — fixture gives syndicate influence 5.
- Golden-test sort order: `_` (0x5F) sorts before letters —
  `faction_state` < `factions`, `score` < `scrap`. Expected arrays in
  goldens must be in actual sort order (cost two cycles in 2.2).
- **The sim finalizer deletes the season's characters** at the end of every
  `Command::simulate` run (`SeasonFinalizer::finalize`, `t/sim_parity.t`
  header). Post-run inspection of `$app->characters` sees an empty table;
  capture bot rows at the finalizer boundary if you need them. The command
  also swaps `MM_DATA_DIR` and deletes cached model attrs during `run` —
  after it returns, cached models point at the (deleted) sim dir.
- Events are suppressed in test mode (`MM_EVENTS` unset) and no content
  file defines a choice event — force choice state by seeding
  `pending_event` on the activity model (shaped as
  `Service::RandomEvents::draw` emits it; see `_seed_choice_event` in
  `t/sim_parity.t`).

## Constraints carried forward

- **Contracts test public seams only.** 3.3 is what makes the Layer-2
  contract tests survive refactors — enforce, don't just document.
- **Plan-file convention:** `docs/plan_*.md` is deleted once fully
  implemented. This file, the layer2 context file, and the plan all go when
  Layer 3 (+ follow-ups, by user decision) are done.
- **Commit discipline:** reason-first message, group related changes,
  review before commit. `make ci-check` before push; `make cover && make
  report` (85%+) and `make indent && make clean` before commit.
- **Reproduce before fixing:** any failing test must be proven to fail for
  the right reason before it's "fixed".
- **Mutation-prove new contract/invariant tests:** done-when claims get
  proven by reintroducing the historical bug and watching the test fail
  for the right reason (the 2.2/2.3/2.4 pattern).
- **State files before writing:** for non-trivial changes, name the
  affected files and call path before coding (AGENTS.md).

## Resume checklist for the next session

1. `git log --oneline -3` — confirm HEAD is at or past `bd935c6`;
   `git status` clean (scratch untracked is fine).
2. Read `docs/plan_test_bed_confidence.md` (Layer 3 = items 3.1–3.4;
   sequencing 3.1 → 3.3 → 3.2 → 3.4; F1–F5 follow-ups listed under their
   layers).
3. Re-run `MOJO_MODE=test prove -l t` to confirm the suite is green before
   adding to it (baseline: 86 files / 1,251 tests / ~126 s at `bd935c6`).
4. Start with **3.1** (TestWorld builder): design it against the seams in
   the section above, land it in `t/lib/` (sibling of TestEnv), migrate one
   representative file first (suggest `t/sim_parity.t` — its `_http_world`
   is already builder-shaped), then migrate the rest incrementally. Watch
   the 90 s budget-target warning start to disappear as per-file boot cost
   goes.
5. Then **3.3** (ban internals from `t/`, extend `t/architecture.t`),
   **3.2** (merge clusters — cheap now that 3.1 landed), **3.4** (mutation
   gates). F1–F5 need user decisions before doc/code rewrites — surface
   them, don't silently fix.
6. After each item: `make verify` + affected tests; `make ci-check` before
   push; commit reason-first. Mark the plan item landed (as done for all of
   Layer 2).