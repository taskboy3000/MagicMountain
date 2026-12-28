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

**Git state at 3.4 close-out (2026-12-28):** HEAD `ba643ae` ("Close 3.4 in
plan docs"), pushed to `origin/main` (in sync; 44 commits were pushed 2026-12-27
after user approval). The 2026-12-26 untracked scratch set was verified
superseded and deleted (`.pi/`, `arch-violations.md`, `failed.md`,
`fixes.todo`, `howto-deligate.md`, `scan_instructions.txt`, `todo.md`);
`.arch-review/` is kept (arch-review workspace; F1 needs `/arch-review`)
and is now gitignored, along with `*.tdy`.

**Status:** Layer 1 and all of Layer 2 are done and committed:
2.1 `c7b2a86` (`t/contract_actions.t`), 2.3 `7dae6a3`
(`t/gameplay_invariants.t`), 2.2 + 2.4 `c23a8a2`
(`t/contract_response_shape.t`, `t/sim_parity.t`). **Layer 3 is COMPLETE** —
3.1, 3.3, 3.2 done 2026-12-27 (3.1: TestWorld builder, 25 files migrated,
season_end_web.t deleted; 3.3: internals gate landed `ebcaadb` + burn-down
`2badd36`, the pinned ledger carries the seam-heavy backlog — see the 3.1 and
3.3 sections below; 3.2: five redundancy clusters merged in six commits
`607f2c7`…`8ad50b3` — see the 3.2 section below) and **3.4 done 2026-12-27**
(`7225114`: `bin/mutation_check` + `t/mutation_catalog.yml`, 13/13 mutations
caught, three survivor gaps fixed — see the 3.4 section below). Suite green:
71 files / 1,405 tests / ~96 s. Close-out remaining: the five findings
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

### 3.1 TestWorld shared fixture builder — DONE (2026-12-27)

**The builder exists:** `t/lib/TestWorld.pm` (sibling of TestEnv; pulls in
TestEnv, so migrated files can drop direct `use TestEnv`/`use Test::Mojo`/
`use File::Temp`/model imports). Regression test: `t/test_world.t` (34
assertions). `TestWorld->create(%opts)` returns `($t, $world)` with keys
`data_dir, csrf, chars, char, account, season, shed` (+`rivals`, +`t2`).

Options: `username` (account AND char name, default 'player'), `season`
(hashref merged OVER defaults — any column: day/length/label/faction_state/
faction_climate/crier_message/status/id), `char` ({score, scrap, ap, ap_max,
onboarding, is_bot, bot_profile_id, `cols` => {extra columns}}),
`shed_items` (N default-profile items), `shed` (arrayref of column
hashrefs merged over the default profile), `rival` (N ranked-above
characters), `no_login`, `no_season`, `no_char`, `bot_login`, `t2` (second
Test::Mojo). `TestWorld->mojo_on($app)` builds a second agent (fresh cookie
jar + the Accept hook) against an existing app — local `_mojo_on` wrappers
should delegate to it.

Defaults: AP 20/20, onboarding 0, day 1, length 30, season id 's1',
syndicate influence 5, default shed profile `thermal_box_001` value 20
estimates 16–24 behaviors ['thermal'].

**Migrated (25):** sim_parity, gameplay_invariants, contract_response_shape,
contract_actions, game_web, home_web, nav_web, fragment_web, controller_web,
market_show_web, reference_web, stand_pat_web, leaderboard, faction_stars,
player_web, prospecting_web, shed_web, skills_web, advisories_suggestion,
pawn_broker_view, result_web, market_visit_web, season_recap,
pawn_ap_exhaustion, pawn_controller. Full suite green after migration:
**87 files / 1,285 tests** (~176 s this run; host timing varies); after the
season_end_web.t deletion below: **86 files / 1,283 tests**.

**Gotchas learned during migration:**

- **`TestWorld->create` returns a LIST — always use list assignment.**
  `my $t = TestWorld->create(...)` binds the LAST value (`$world`, an
  unblessed hashref), not `$t`. Use `my ($t) = ...` or `my ($t, $w) = ...`.
  (Cost one debug cycle in result_web.t: `$t->app` died with "unblessed
  reference".)
- **The builder's character is hardcoded to `season_id => 's1'`.** Tests
  that override the season `id` (e.g. season_recap's s_other/s_big/s_leg)
  must use `no_char`, or the character dangles against a missing season.
- **Post-boot mutation is fine and often preferred** for state that depends
  on runtime values (market customer `desired_behaviors`, `pending_activity_
  id`, budget) or that needs the account id first (SeasonRecord `player_id`).
  Use `$t->app->{model}` handles (characters/shed/market/activities/
  season_records/disposition) — see market_visit_web.t, season_recap.t,
  pawn_broker_view.t::_start_pawn_session.
- **Seeding climate/behaviors at build time beats post-boot surgery** where
  possible (the `season` option takes `faction_climate`; `shed` takes
  behaviors) — shed_web.t, advisories_suggestion.t, home_web.t do this.
- **`no_login` worlds** skip the builder's POST /sessions (no stray login
  assertions in the test output) — season_recap.t's main world logs in
  inside its 'first visit' subtest instead.
- Mutating `$w->{char}` (the pre-boot row copy) after boot works for seeding
  `pending_activity_id`/`result` (matches old test behavior).

**Scope decisions (user, 2026-12-27) — 3.1 closed:**

- `t/season_end_web.t` — **deleted**. It was a placeholder: the only test
  subtest ('end season via web') was commented out because the web
  season/end route is CLI-only, so the file hand-rolled a world for a test
  that asserted nothing. The CLI path is covered by `t/end_season.t`
  (`$app->commands->run('end_season')`).
- `t/ap_ownership.t` — **left as-is**. Its `TestCharacter` stub
  (`t/lib/TestCharacter.pm`, in-memory, no persistence) is an accepted
  unit-test seam, not hand-rolled app/account/character/season setup.
- Session/auth files (`session.t`, `session_cap.t`, `session_fragment.t`,
  `pvp_web.t`, `init.t`, `skill_training.t`, `create_season.t`) — **out of
  scope**. They test anonymous/session/season-auto-creation paths, not the
  full-fixture setup the done-when targets.

Done-when met: no web test hand-rolls app/account/character/season setup.
Next per the plan's sequencing: **3.3** (ban internals in `t/`, extend
`t/architecture.t`), then 3.2, then 3.4.

Constraints (still apply to any further migration):

- Fixtures stay **model-based in tempdirs** — never `write_file` to
  `*.json` (AGENTS.md test convention).
- `create()` does not generate an ID — save the account before reading
  `getCol('id')` (the builder does this).
- Season fixture carries a non-empty `faction_state` (syndicate influence 5)
  or `Crier.pm` trips an uninitialized-leader warning.
- Migrate incrementally — each migrated file is a small reason-first commit;
  `make perlcritic` + perltidy clean; run the file before committing.

### 3.2 Merge redundancy clusters — DONE (2026-12-27, `607f2c7`…`8ad50b3`)

**Landed:** suite 86 files / 1,461 tests / ~113 s → **71 files / 1,398
tests / ~103 s**. Six commits, one per cluster (plus the shed follow-up
that completed the 4 → 2 target). Full detail is in the plan file's 3.2
entry; the cluster outcomes:

| Cluster | Before | After | Hosts |
|---|---|---|---|
| Season lifecycle | 7 | 2 | `season_lifecycle.t` (+end_season, season_numbering, create_season, startup_catchup_helpers), `season_recap.t` (+service_season_recap) |
| Market visit | 5 | 3 | `market_visit_web.t` (+market_show_web, stand_pat_web via `setup_defense`); `market_visit.t`, `market_dynamics.t` stay |
| Sessions/auth | 3 | 1 | `session.t` (+session_fragment block-scoped app, +session_cap `make_app`) |
| Shed/decay | 4 | 2 | `shed.t` (+model_shed_item CRUD, +decay.t math via `make_decay_item`); `shed_web.t` stays |
| Bot maintenance/rollover | 8 | 4 | `bot_maintenance.t` (+command_advance_day, +maintenance_callback), `maintenance.t` (+maintenance_backup, +maintenance_window_deadline); `bot_turn.t`, `bot_window_fence.t` stay (re-triaged, user decision) |

**Merge patterns that worked (reuse for any future test surgery):**

- **Per-subtest / per-block worlds.** Absorbed subtests keep their original
  world setup: `local $ENV{MM_DATA_DIR} = $dir` inside the subtest, or a
  bare block with its own tempdir + app (session_fragment, maintenance
  window-deadline, shed model CRUD). File-scope worlds of the host stay
  untouched; blocks shadow names (`$tf`/`$auth_frag`) to avoid collisions.
- **Verbatim subtest moves.** Labels and assertion bodies unchanged — that
  is what makes the TAP label comparison a valid coverage check. Only
  mechanical renames where helpers collide (`make_item` →
  `make_decay_item`; duplicate `$D` deduped when values are identical).
- **Coverage verification:** run old + new files, extract TAP labels
  (`perl -ne 'print "$1\n" if /^\s*(?:not )?ok \d+ - (.*)$/' | sort`),
  `comm` the sets. Season lifecycle came out 50 = 50 leaves exact; recap's
  only deltas were RNG-data variants (faction-event count varies 1–2 by
  design, hash-seed randomization per process).
- **Config inheritance check:** when a merged subtest inherits the host's
  `MM_CFG_FILE`, verify the difference is inert (bots count 1 vs default 0
  is inert when the world has no bot characters — `Command::bot_turn`
  exits 0 with "No bot characters in active season").
- **Framework mixing:** Test2::V0 hosts absorb Test::More files fine for
  basic assertions (is/ok/subtest/cmp_ok/diag/skip); Test2::V0 lacks
  `use_ok`/`require_ok` — none of the merged season files used them.

**Gates:** full suite green after every cluster; `t/architecture.t`
internals gate green with the ledger unchanged (no merged file added a
private ref or `->table` mutation — verified by running the gate's own
patterns over the absorbed files before merging); perlcritic + perltidy
clean; `make verify` green. No committed doc references the deleted files
(the `docs/review/` hits are dated 2026-12-07 audit snapshots; the plan's
own sequencing note about deleting plan files still applies at close-out).

### 3.3 Ban internals access in tests — DONE (`ebcaadb` gate + `2badd36` burn-down)

**The gate exists:** `t/architecture.t` now scans `t/*.t` + `t/lib/*.pm`
(architecture.t itself excluded) with two rules:

- **Private refs:** `->_\w+` (any `_`-prefixed member via `->`, camelCase
  like `_saveTable` included — the old `\->_[a-z_]+\(` count missed
  paren-less calls like `$maint->_rollover` and camelCase).
- **`->table` mutations:** assignment into `->table->{...}` and
  `delete ... ->table->{...}`. Read-only iteration (`keys`/`values %{
  $model->table }`) stays ALLOWED per the AGENTS.md batch pattern.

Full-line comments are stripped before matching (decay.t:37's prose
doesn't trip it; no trailing-comment hits exist — re-check if that
changes). **Exception ledger:** `%internals_exceptions` pins the known
count per file per rule; a count ABOVE the pin fails, so files may not
gain new violations and the ledger only shrinks.

**Re-verified inventory (2026-12-27, broader pattern):** 95 private refs
across 11 files + 21 `->table` mutations. The original counts (86 / 33)
were from the paren-only pattern and predate the 3.1 deletions.

**Migrated (mechanical wins, in `ebcaadb`):**

- `t/shed.t` `make_item` — public `create()` replaces the vestigial
  `$item->table->{x} = {}` seed + setCol loop (`_item_view` reads `getCol`
  from `row` only; 31 assertions unchanged before/after).
- `t/market_dynamics.t` 2 sites — `$m->rules->dynamic_multiplier(...)`
  (the Activity's `_dynamic_multiplier` is a thin delegation whose own
  comment says the rule lives in the service).
- `t/market_visit.t` 5 sites — `$m->rules->faction_by_id` /
  `$m->rules->loyalty_bonus`. Subtest labels renamed to the public names.

**Remaining pinned backlog (burn down, file by file):**

| File | Pinned | What | Burn-down seam |
|---|---|---|---|
| service_random_events.t | 42 | `_load` YAML-validation `dies_ok` probes | no public seam; would need a public loader or keep excepted |
| dominance_finds.t | 18 | `_finds_summary` text probes | public via `calculate_climate`/`ensure_mountain_data` → `$fc->{finds_summary}` |
| activity_prospecting.t | 17 | `_find_spec`/`_apply_defaults`/`_specs` oracles | read expectations from the content YAML; drive via `dispatch` |
| market_visit.t | 3 | `_pick_reaction` (Activity-internal YAML reactions) | no public seam |
| model.t 1 (+16 tables), model_save_table_edit.t (+5 tables) | — | model-layer tests exercising the model's own internals | keep pinned (lib-side Model.pm exemption parity) |
| shed.t | 1 | `_item_view` probe (blessed fake self) | public seam is the `/shed` route (covered in shed_web.t) |

**Burned down 2026-12-27 (pins removed):** `_saveTable` → public
`save_table` (bot_routine.t 1, service_pvp.t 2); `_rollover` → public
`force_close_window` (bot_window_fence.t 2, maintenance.t 1 — with no bot
pids in flight, force_close_window is the production watchdog path that
calls `_rollover`, so the tests now drive the real trigger). Also
mechanical: market_dynamics.t/market_visit.t rules-delegation calls and
shed.t `make_item` → public `create()` (in `ebcaadb`).

Migration rule (unchanged): move to a public API, or delete the probe
along with the code it probes — a test reaching into internals is usually
testing the wrong seam.

### 3.4 Behavior gates over statement coverage — DONE (2026-12-27, `7225114`)

**Landed:** `bin/mutation_check` + `t/mutation_catalog.yml` (13 mutations
across `Service::PawnCalculator`, `Service::Market` pricing, and
`Activity::Prospecting` push math, each paired with the test files that must
fail) and `make mutate` as the gate. Per the approved approach it is NOT in
the default `ci-check` — it is a pre-push / pre-economy-change gate like
`bin/run_sims`. AGENTS.md gained the regression-test convention.

**First run: 10/13 caught, 3 survived — real gaps, all fixed:**

| Survivor | Why it survived | Fix |
|---|---|---|
| `pawn_smuggling_floor` | `apply_smuggling` had no direct test at all | 5 unit tests in `t/pawn_calculator.t` (skill reduction, 0.02 floor binding from low chance, missing column) |
| `market_stand_pat_cap` | no test pushed `stand_pat_chance` past the 0.85 cap | formula + cap subtest in `t/market_dynamics.t` (contributions, other-faction standing ignored) |
| `prospect_collapse_cap` | **equivalent mutant** — `rand() < chance` collapses deterministically for any chance ≥ 1.0, so the 1.0 cap changes no observable behavior | documented as excluded in the catalog; replaced with the `collapse_chance_mult` season-modifier probe (a documented TUNING.md knob with zero coverage) |

The replacement probe (`prospect_collapse_season_mult`) is worth remembering:
the collapse roll is push()'s second `rand()` call (growth consumes the
first), and the test **calibrates its srand seed at runtime** — searching for
a seed whose second roll lands in the (0.0064, 0.064) discriminating window —
so the collapse/survive outcome flips deterministically when the season
modifier is ignored, on any perl's rand sequence.

**Gotcha learned:** `local *CORE::GLOBAL::rand = sub { ... }` does NOT
intercept bare `rand()` calls in code compiled before the stub exists
(verified on perl 5.32 — pre-compiled ops bind to the builtin, and even
explicit `CORE::rand()` in such code is unaffected). Seed calibration via
`srand()` is the reliable determinism tool here; `srand(42)`-style fixed
seeds are also already used (`t/market_visit.t`).

**Tool mechanics:** each mutation is written over the real lib file, the
targeted tests run via `prove`, and the original is restored immediately
plus from an END block (crash safety net); the tool refuses to start if any
catalog target file has uncommitted changes. Anchor validation: each
`search` string must occur exactly once — a stale anchor fails loudly
instead of silently testing nothing. Final run: **13/13 caught, 0 survived,
0 stale** (~40 s).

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

1. `git log --oneline -8` — confirm HEAD is at or past the 3.4 close-out
   (`7225114` "Close 3.4: behavior gates" or later); `git status` clean
   (untracked scratch is fine).
2. Read `docs/plan_test_bed_confidence.md` (Layer 3 = items 3.1–3.4;
   sequencing ends at 3.4 — **all of Layer 3 is done**; F1–F5 follow-ups are
   listed under their layers) and the **3.1 section above** (builder options
   and migration gotchas — still the reference for any new test fixtures),
   the **3.2 section above** (merge patterns, if more test surgery is
   needed), and the **3.4 section above** (mutation-tool mechanics, if the
   economy catalog grows).
3. Re-run `MOJO_MODE=test prove -l t` to confirm the suite is green before
   adding to it (baseline: **71 files / 1,405 tests**, ~96 s at the 3.4
   close-out; host timing varies).
4. **All of Layer 3 (3.1, 3.3, 3.2, 3.4) is closed.** The remaining work is
   the **F1–F5 follow-ups** (see the status block above): each needs a user
   decision before any doc/code rewrite, because the tests pin the real
   behavior and the rewrites are separate changes that need `/arch-review`.
   The 3.3 gate's pinned ledger (`t/architecture.t`) carries the deferred
   seam-heavy burn-down; lower a pin only by clearing it, never raise one.
5. For any economy-module change: add a catalog entry to
   `t/mutation_catalog.yml` and run `make mutate` (not in `ci-check` — it is
   a pre-push / pre-economy-change gate, like `bin/run_sims`). See the 3.4
   section for the anchor/stale rules and the seed-calibration pattern.
6. After each item: `make verify` + affected tests; `make ci-check` before
   push; commit reason-first. Mark the plan item landed (as done for all of
   Layer 2 and all of Layer 3). Delete `docs/plan_*.md` only when ALL of
   Layer 3 + follow-ups are done (plan-file convention) — i.e. after F1–F5
   are resolved.