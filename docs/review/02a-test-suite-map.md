# Test Suite Map — t/ directory

Factual survey of `/Users/jjohn/src/magic_mountain/t/` produced for the test-suite
audit. No recommendations; observations only.

- **76 `.t` files, 13,716 lines total** (plus 3 helper modules in `t/lib/`).
- Suite entry point: `make test-perl` → `MOJO_MODE=test prove t`.
- `make ci-check` → `test-budget test-js walkthrough perlcritic verify`.

---

## 1. Per-file inventory and classification

Legend — STYLE:
- **INT** = integration (Test::Mojo, hits HTTP routes, checks status/rendered output/JSON)
- **UNIT** = direct module/service/model/command calls, no HTTP
- **E2E-CMD** = runs a `MagicMountain::Command` end-to-end through a real app
- **META** = static/source-grep checks, no runtime behavior
- **DEAD** = active assertions disabled / unreachable code

Fragility flags: **HTML** = asserts on exact rendered markup/text; **PRIV** = calls
private (`_`-prefixed) methods; **TABLE** = touches `->table` internals;
**GH-SKIP** = `plan skip_all` under `$ENV{GITHUB_ACTIONS}`.

| File | Lines | Target(s) | Style | Flags / notes |
|---|---|---|---|---|
| activity_prospecting.t | 758 | Activity::Prospecting (via TestCharacter fakes) | UNIT | PRIV (`_find_spec`, `_apply_defaults`, `_decay_modifiers`, `_pick_signal`, `_pick_collapse`); FakeApp/FakeLogger |
| activity.t | 157 | MagicMountain::Activity base | UNIT | FakeApp/FakeTranscript/FakeLogger |
| advisories_suggestion.t | 186 | Controller::Home + Service::Suggestion | INT | JSON (7); GH-SKIP |
| architecture.t | 52 | Boundary rules (Activities/Controllers/Templates) | META | greps lib/ + templates/ source text |
| bot_agent.t | 223 | Bot::Agent HTTP client vs app routes | INT | Test2::V0 |
| bot_maintenance.t | 106 | Bot rollover maintenance (app-level) | INT | JSON (1); not GH-skipped |
| bot_routine.t | 283 | Bot::Routine full cycles via Bot::Agent | INT | Test2::V0 |
| bot_sell_policy.t | 37 | Bot::SellPolicy (pure fns) | UNIT | Test2::V0 |
| bot_simulate.t | 111 | Command::simulate (multi-day sim) | E2E-CMD | Test::Mojo used only as app factory |
| bot_skill_policy.t | 149 | Bot::SkillPolicy (inline mock skills data) | UNIT | — |
| bot_turn.t | 135 | Command::bot_turn | E2E-CMD | `commands->run('bot_turn')` |
| command_advance_day.t | 40 | Command::advance_day | E2E-CMD | direct `MagicMountain->new` + startup |
| command_delete_account.t | 101 | Command::delete_account | E2E-CMD | direct app startup |
| controller_web.t | 171 | Sessions/Prospecting/Market/Idle/Skills/Nav | INT | JSON (29); GH-SKIP |
| create_season.t | 57 | Command::create_season --force | E2E-CMD | Test2::V0 |
| crier.t | 218 | MagicMountain::Crier | UNIT | FakeSeason |
| decay.t | 298 | ShedItem::compute_decay / apply_daily_decay | UNIT | comment: "Never pokes $model->table" |
| dominance_finds.t | 150 | Service::Dominance | UNIT | PRIV (`_finds_summary`, `_sell_side_hint`) |
| dominance_mountain_data.t | 182 | Service::Dominance + Model::Season | UNIT | FakeApp |
| dominance_positions.t | 103 | Service::Dominance positions | UNIT | — |
| end_season.t | 121 | Command::end_season | E2E-CMD | TABLE (`$app->shed->table`) |
| faction_snapshot.t | 72 | Model::FactionSnapshot | UNIT | — |
| faction_stars.t | 90 | Controller::Factions fragment | INT | HTML (10); GH-SKIP |
| faction_state.t | 153 | Activity::MarketVisit faction state | UNIT | FakeApp/FakeDispositionStore |
| fragment_web.t | 194 | `_format=fragment` variants (shed/player/skills/season/…) | INT | HTML (17); GH-SKIP |
| game_web.t | 297 | Controller::Game (`/game`) | INT | JSON (40), HTML (2); GH-SKIP |
| home_web.t | 424 | Controller::Home (`/home`, fragment) | INT | JSON (14), HTML (5); GH-SKIP |
| init.t | 42 | Command::init --force | E2E-CMD | Test2::V0 |
| js_syntax.t | 18 | public/js/*.js syntax | META | shells out to `node --check` |
| leaderboard.t | 46 | Controller::Leaderboard | INT | JSON (5); GH-SKIP |
| maintenance.t | 193 | MagicMountain::Maintenance deadline logic | UNIT | FakeApp/FakeLogger/FakeDailyMaintenance; `## no critic` |
| maintenance_backup.t | 76 | Backup logic | UNIT | **re-implements `_backup_data` inline** — tests a copy, not prod code |
| maintenance_callback.t | 194 | `$maint->on_maintenance` (all 8 steps) | UNIT | Test::Mojo only as app factory; calls callback directly |
| maintenance_window_deadline.t | 148 | Maintenance deadline vs wedged subprocess | UNIT | IO::Socket listener + `sleep 0.05` polling loop |
| market_dynamics.t | 292 | Activity::MarketVisit dynamics | UNIT | PRIV (`_dynamic_multiplier`); FakeApp |
| market_visit.t | 767 | Activity::MarketVisit | UNIT | PRIV (`_pick_reaction`, `_faction_by_id`, `_apply_loyalty_bonus`); FakeDispositionStore |
| market_visit_web.t | 430 | /market begin/offer/send_away/accept_counter/stand_pat | INT | JSON (32), HTML (5); GH-SKIP |
| model.t | 521 | MagicMountain::Model base | UNIT | TABLE (many — it is the model's own unit test) |
| model_account.t | 42 | Model::Account columns | UNIT | — |
| model_artifact_disposition.t | 76 | Model::ArtifactDisposition | UNIT | — |
| model_character.t | 58 | Model::Character columns | UNIT | asserts exact full column list |
| model_character_invariants.t | 132 | Character AP/score invariants | UNIT | — |
| model_delete.t | 58 | Model::Character delete | UNIT | — |
| model_save_table_edit.t | 65 | Model save() vs mutated table | UNIT | TABLE (by design — tests that pattern) |
| model_season.t | 55 | Model::Season columns | UNIT | asserts exact full column list |
| model_shed_item.t | 60 | Model::ShedItem | UNIT | — |
| model_validate.t | 68 | Character setCol invariants | UNIT | — |
| model_version.t | 99 | Model `_version` key on disk | UNIT | asserts on raw JSON file structure |
| nav_web.t | 506 | Controller::Nav (`/nav`, `/nav/toggle`) | INT | JSON (33); GH-SKIP |
| pawn_ap_exhaustion.t | 86 | /pawn, /shed?view=pawn, /pawn/offer 409 | INT | JSON (3), HTML (3); not GH-skipped |
| pawn_calculator.t | 26 | Service::PawnCalculator | UNIT | 100-roll randomness assertions |
| pawn_controller.t | 100 | Controller::Pawn (`/pawn`, `/pawn/offer`) | INT | JSON (2); not GH-skipped |
| pawn_policy.t | 93 | Bot::PawnPolicy (pure fns) | UNIT | Test2::V0 |
| player_web.t | 117 | Controller::Player (`/player`, fragment) | INT | JSON (6), HTML (1); GH-SKIP |
| prospecting_events.t | 375 | Activity::Prospecting events | **DEAD** | `done_testing()` at line 13, then `__END__`; comment: "These tests are flaky and need rebuilding"; 362 lines unreachable |
| prospecting_web.t | 140 | /prospecting begin/push/stop | INT | JSON (14), HTML (4); GH-SKIP |
| pvp_web.t | 77 | /pvp page + fragment | INT | JSON (3); GH-SKIP |
| rate_limiter.t | 206 | MagicMountain::RateLimiter | UNIT | injects `time_func`; `use lib '.'` |
| reference_web.t | 77 | Controller::Reference | INT | JSON (3), HTML (4); GH-SKIP |
| report_command.t | 316 | Command::report | E2E-CMD | — |
| result_web.t | 351 | Controller::Result (`/result`, continue/dismiss) | INT | JSON (25), HTML (8); GH-SKIP |
| season_end_web.t | 77 | Controller::Season (`/season/end`) | INT | JSON (2); GH-SKIP |
| season_lifecycle.t | 189 | Service::SeasonManager + bot seeding | UNIT | Test2::V0; production methods |
| season_numbering.t | 47 | Season numbering across archived seasons | E2E-CMD | direct app startup |
| season_recap.t | 166 | Season recap page | INT | HTML (16), JSON (19); GH-SKIP |
| service_pvp.t | 278 | Service::PvP (apply_pressure, consume, rank) | UNIT | Test::Mojo as app factory; TABLE (`$pressures->table` x2) |
| service_random_events.t | 788 | Service::RandomEvents | UNIT | PRIV (`_load`, `_events_for_pool`, `_select`, `_format_effect` — ~50 calls); asserts exact effect strings |
| session.t | 280 | Sessions auth/recover/logout flows | INT | JSON (28); GH-SKIP |
| session_cap.t | 99 | max_concurrent_sessions cap | INT | JSON (12); GH-SKIP |
| session_fragment.t | 141 | /sessions/* fragments | INT | HTML (27 — `TOKEN REQUIRED` etc.); JSON (8); GH-SKIP |
| shed.t | 163 | Controller::Shed internals | UNIT | PRIV (`_item_view`, `_apply_filters`); TABLE (`$item->table->{x}`) |
| shed_web.t | 172 | Controller::Shed (`/shed`) | INT | JSON (6); GH-SKIP |
| skill_training.t | 120 | Service::SkillTraining | UNIT | Test::Mojo as app factory; 0 route calls |
| skills_web.t | 228 | Controller::Skills (`/skills`, purchase) | INT | JSON (25); GH-SKIP |
| stand_pat_web.t | 124 | /market/stand_pat | INT | JSON (8); GH-SKIP |
| transcript.t | 61 | Model::Transcript (JSONL append) | UNIT | — |

---

## 2. Aggregate counts

| Metric | Count |
|---|---|
| Total `.t` files | 76 |
| Total lines | 13,716 |
| Files using Test::Mojo (imported) | 31 |
| …of which actually hit HTTP routes | 23 |
| …Test::Mojo used only as app factory (0 route calls) | 8 (bot_simulate, maintenance_callback, service_pvp, skill_training, + 4 others where routes appear only in setup) |
| Files using Test::MockModule / Test::MockObject / `->mock()` / `->override` | **0** |
| Files using hand-rolled fakes (`FakeApp`, `FakeLogger`, `FakeSeason`, `FakeDispositionStore`, `TestCharacter`) | ~14 |
| Files skipped wholesale on GitHub Actions (`GITHUB_ACTIONS` skip_all) | **22** |
| Files asserting on HTML/markup text (`content_like`/`text_like`/`element_exists`/`content_is`) | 13 |
| Files asserting on JSON structure (`json_struct`/`json_is`/`json_has`/`->json`) | 24 |
| Files using tempdirs/tempfiles | 71 of 76 |
| Files using committed fixtures | 0 |
| Files booting the full app (`MagicMountain->new` + startup or `TestEnv->create_app`) | 41 |
| Files calling `commands->run(...)` (command-level E2E) | 6 |
| Tests invoking bin/walkthrough | 0 (walkthrough is a separate 469-line `make ci-check` step) |
| `subtest` blocks | 569 |
| Direct assertion calls (`ok/is/isnt/like/unlike/cmp_ok/is_deeply/done_testing`) | ~830 |
| Test2::V0 files (mixed with Test::More elsewhere) | 7 |
| Files writing `*.json` state files directly with `write_file` | 1 (maintenance_backup.t, 4 writes) |

### Helper modules (t/lib/)

| Helper | Users | Notes |
|---|---|---|
| TestEnv.pm | 73 of 76 files | Forces `MOJO_MODE=test`, fixes `MM_RAND_SEED=42`, `create_app` auto-adds `Accept: application/json` for JSON requests; its comments document the GH-skip pattern as a workaround for "flaky Mojo::Reactor::EV race conditions on CI" |
| TestCharacter.pm | 6 files | In-memory character stand-in |
| TestAuth.pm | **0 files** | Dead helper (bcrypt token fixtures), referenced nowhere |

---

## 3. Duplicate / overlapping coverage clusters

1. **Season lifecycle** — `create_season.t`, `end_season.t`, `season_numbering.t`,
   `season_lifecycle.t`, `season_end_web.t`, `season_recap.t`,
   `command_advance_day.t` all construct seasons and drive day/season transitions
   through overlapping paths (command vs service vs web).
2. **Market visit** — `market_visit.t` (767 lines, unit), `market_visit_web.t`
   (430 lines, HTTP), `stand_pat_web.t`, `market_dynamics.t`, `faction_state.t`:
   five files covering Activity::MarketVisit begin/offer/stand-pat/dynamics.
3. **Prospecting** — `activity_prospecting.t` (758 lines, unit), `prospecting_web.t`,
   `controller_web.t` (also posts `/prospecting/begin`), `prospecting_events.t`
   (dead). Overlap on begin/push/stop semantics.
4. **Shed / decay** — `shed.t` (controller privates), `shed_web.t` (HTTP),
   `decay.t` (model methods), `model_shed_item.t` (model CRUD): four files on
   shed items and value decay.
5. **Pawn** — `pawn_calculator.t`, `pawn_policy.t`, `pawn_controller.t`,
   `pawn_ap_exhaustion.t`: policy math, controller routing, and exhaustion overlap.
6. **Sessions/auth** — `session.t`, `session_fragment.t`, `session_cap.t`,
   `controller_web.t` (posts `/sessions` 2x), plus every web test's login setup
   (`post /sessions` appears in 15+ files).
7. **Bot maintenance/rollover** — `bot_maintenance.t` and `maintenance_callback.t`
   both drive the maintenance callback and assert day-advance/AP-reset;
   `maintenance.t`, `maintenance_window_deadline.t`, `maintenance_backup.t` cover
   the deadline machinery three ways.
8. **Game page** — `game_web.t` (13 GETs), `pvp_web.t`, `fragment_web.t`,
   `result_web.t` (4 GETs), `home_web.t` all overlap on `/game`-adjacent rendering.
9. **Model columns** — `model_account.t`, `model_character.t`, `model_season.t`
   each assert the *exact full column list* via `is_deeply($model->columns, [...])`.

---

## 4. Internals-access observations (AGENTS.md boundary rules)

AGENTS.md forbids `$model->table->{$id}`, `$self->{row}` access outside model
classes, and controllers implementing rules. Tests touching those internals:

| File | Access | Note |
|---|---|---|
| t/shed.t:22 | `$item->table->{x} = {}` | direct table write on a ShedItem |
| t/shed.t | `Controller::Shed::_item_view`, `::_apply_filters` | private controller methods called directly (~10 sites) |
| t/end_season.t:94, t/season_end_web.t:70 (commented) | `$app->shed->table` | direct table read |
| t/service_pvp.t:119,168 | `$pressures->table` | direct table iteration |
| t/model.t (17 sites), t/model_save_table_edit.t | `$m->table->{...}` | model base-class unit tests — the accessor under test |
| t/activity_prospecting.t | `_find_spec`, `_apply_defaults`, `_decay_modifiers`, `_pick_signal`, `_pick_collapse` | private Activity methods (11 sites) |
| t/dominance_finds.t | `_finds_summary`, `_sell_side_hint` | private service methods (20 sites) |
| t/market_dynamics.t | `_dynamic_multiplier` | private method (2 sites) |
| t/market_visit.t | `_pick_reaction`, `_faction_by_id`, `_apply_loyalty_bonus` | private methods (10 sites) |
| t/service_random_events.t | `_load`, `_events_for_pool`, `_select`, `_format_effect` | private methods (~50 sites — bulk of the file) |
| t/prospecting_events.t | `_conditions_pass` | dead code (post-`__END__`) |

`t/architecture.t` enforces three boundaries by grepping **source text**
(no `$self->app->transcript` in Activities, no `->row` in Controllers with a
named exception for Controller/Game.pm, no mutation calls in templates) — it
does not check test code.

---

## 5. Time-budget mechanism

- `bin/check_test_budget` (2,303 bytes): compares wall-clock elapsed time
  (marker mtime → now) against a committed baseline.
- Marker: `t/.test_budget_start` (0-byte, touched by `make test-budget`).
- Baseline: `t/.test_budget.yml` — recorded **Thu Aug 13 2026, total_seconds: 88**.
- Env knobs: `MM_TEST_BUDGET_TARGET_SECONDS` (default **90**, over → warning),
  `MM_TEST_BUDGET_TOTAL_FACTOR` (default **1.3**, elapsed > baseline×1.3 → FAIL).
- `make ci-check` runs `test-budget` (full `prove t` + gate). Baseline is
  machine-relative; rebaseline via `make test-budget-baseline`.
- Current recorded budget (88 s) sits just under the 90 s nominal target.

---

## 6. Other notable facts

- **22 of 31 Test::Mojo files are skipped on GitHub Actions.** The 9 that run on
  CI: bot_agent, bot_maintenance, bot_routine, bot_simulate, maintenance_callback,
  pawn_ap_exhaustion, pawn_controller, service_pvp, skill_training. TestEnv.pm
  attributes the skips to "flaky Mojo::Reactor::EV race conditions on CI".
  Locally (`make test-perl`) all 31 run.
- `t/prospecting_events.t` is 375 lines of which 362 are unreachable
  (`done_testing()` before `__END__`), flagged in-file as "flaky and need rebuilding".
- `t/maintenance_backup.t` tests an inline re-implementation of the backup logic
  ("Test the backup logic inline, same as Maintenance::_backup_data") rather than
  the production method.
- `t/maintenance_window_deadline.t` uses a real TCP listener plus `sleep 0.05`
  polling — the only wall-clock-sleeping test found.
- `t/pawn_calculator.t` asserts randomness properties over 100 rolls
  (`hits at least 2 different values`) despite the global `MM_RAND_SEED=42`.
- No mocking framework is used anywhere; isolation is via hand-written Fake*
  packages and injected `time_func`/seed env vars.
- Coverage gate: `make cover && make report` (85%+ per AGENTS.md), separate from
  the time budget.
