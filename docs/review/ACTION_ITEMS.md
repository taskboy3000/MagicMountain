# ACTION_ITEMS — Prioritized Code Quality & Gameplay Plan

**Date:** 2026-12-07
**Basis:** `docs/review/` chunks 01–06 (baseline, test audit, architecture
map, gameplay facts + verdict, latent bug hunt, process observations). Every
item below traces to verified evidence in those documents.

**How to read this:** P0 = unblocks everything else or is a verified live
bug; P1 = high leverage, moderate effort; P2 = valuable but sequential or
needs design decisions; P3 = cleanup. Items marked **[design]** need your
approval as a plan before code (per AGENTS.md planning discipline); items
marked **[verified]** have been confirmed in code this review.

---

## P0 — Restore truth to the feedback loop

The suite is green but the HTTP layer has **zero CI coverage**: 22 of 31 web
integration tests skip on GitHub Actions behind a hardcoded `skip_all`
blamed on "flaky Mojo::Reactor::EV race conditions" (`t/lib/TestEnv.pm:12`).
Nothing else on this list can be safely verified until this is fixed.

- [x] **P0.1 — Re-enable CI web tests via the Poll reactor.** **[verified]**
  Full suite passes locally with `MOJO_REACTOR=Mojo::Reactor::Poll` forced
  (76 files, 877 tests, 81 s). Steps: set the env in `TestEnv.pm` BEGIN and
  in `.github/workflows/test.yml`; delete the 22 `plan skip_all` lines; run
  CI. If tests fail there, those are real bugs/races the skips were hiding —
  triage individually rather than re-skipping.
  *Done when:* CI runs and passes (or fails with triaged, real failures) on
  all 76 test files.
  **Done 2026-12-07:** Poll forced in `TestEnv.pm` BEGIN + CI workflow; all
  22 skip blocks deleted; local suite green (75 files / 875 tests / 77 s —
  one fewer file than the review's count because P0.2 deleted the dead
  `prospecting_events.t`). CI confirmation on push.

- [x] **P0.2 — Delete or rebuild `t/prospecting_events.t`.** **[verified]**
  362 of 375 lines are unreachable after `done_testing()`/`__END__`; header
  says "flaky and need rebuilding". Dead files train people to ignore the
  suite. Delete now; rebuild only if prospecting events need coverage that
  P0.1's revived tests don't provide.
  **Done 2026-12-07:** deleted (recoverable from git history at
  `b8cade7:t/prospecting_events.t` if a rebuild is ever wanted).

- [x] **P0.3 — Fix `t/maintenance_backup.t` to test production code.**
  **[verified]** It re-implements `_backup_data` inline and tests its own
  copy ("Test the backup logic inline, same as Maintenance::_backup_data").
  Point it at `MagicMountain::Maintenance::_backup_data` (or make the method
  public and test that). As-is it provides zero protection.
  **Done 2026-12-07:** method renamed public (`backup_data`; sole caller
  `_rollover` updated); test rewritten against the production method
  through a stub app, and the failure subtest now actually exercises the
  production failure path (read-only day dir → assert warn, not die).

- [x] **P0.4 — Quiet test logging and stop leaking secrets.** **[verified]**
  No `MM_LOG_LEVEL` override in test mode; every run emits model save/load
  debug spam and the first 16 chars of the session secret
  (`MagicMountain.pm:369-372`). Set test log level to warn; delete or fully
  mask the secrets log line.
  **Done 2026-12-07:** `MM_LOG_LEVEL=warn` forced in `TestEnv.pm` BEGIN;
  secrets log line reduced to count-only (no material, any level).

## P1 — Verified live bugs (small, surgical)

- [x] **P1.1 — GET must not mutate state: `Controller/Market.pm:28-36`.**
  **[verified]** The market `show` GET clears `last_sale`/`last_message` and
  saves — any reload, fragment re-render, or prefetch destroys the "last
  sale" message before the player reads it; two tabs race each other. Make
  consumption explicit (POST dismiss) or make the read non-destructive with
  a seen-flag. Add a regression test that renders twice.
  **Done 2026-12-07:** chose the non-destructive-read option, but simpler
  than a seen-flag: the write side already owns the full message lifecycle
  (new offer clears both, each sale overwrites, new customers start clean —
  `MarketVisit.pm:301-317,390-392,1011,1154`), so the read-side clearing was
  redundant. Deleted the mutation; GET is now idempotent. Regression test
  `t/market_show_web.t` renders twice and asserts persisted state untouched;
  verified failing (4/15) before the fix, passing after. No JS/template/
  route changes needed.

- [x] **P1.2 — Record real player count for season recaps.** **[verified]**
  `Model/SeasonRecord.pm:116-120` hardcodes `$seasonPlayers = 5` under a
  literal `# this is an existing bug` comment; rank tiers are wrong for any
  player count ≠ 5 (hidden today only because default bot count = 5). Have
  `SeasonFinalizer` compute `players_competing` (the comment already names
  the fix) and use it.
  **Done 2026-12-07:** `SeasonFinalizer` records
  `story_highlights.players_competing` (= characters in the season, one
  record per player); `build_season_report` uses it for the rank band.
  Legacy records (pre-fix) fall back to counting the season's archived
  records — the archive has exactly one row per competitor. Tests written
  first and verified failing: `t/end_season.t` asserts the new highlight via
  the production `end_season` command; `t/season_recap.t` adds rank-band
  subtests (rank 6 of 8 renders MEETS EXPECTATIONS, not BELOW BASELINE;
  legacy record derives its count). Bonus fix found by the new tests: the
  fragmented market section passed a partial data hash, and
  `market.html.ep` references `top_faction`/`influence` unconditionally —
  Mojo::Template declares lexicals only for keys present at include time, so
  the template failed strict compilation (500) whenever a season ended with
  no faction influence. The section now always carries the complete data
  contract.

- [x] **P1.3 — Fence bot actions against day rollover.** **[verified]**
  Both force-close paths (deadline timer `Service/DailyMaintenance.pm:220`,
  watchdog `Maintenance.pm:117-131`) roll over without reaping the bot
  subprocess; bots can act on the daemon after the day/season changed.
  Reap (waitpid with timeout) before `_rollover`, and/or reject bot actions
  whose season-day predates the rollover.
  **Done 2026-12-08 — both halves implemented (reap-first + epoch fence).**
  Both force-close paths now delegate to a new
  `Maintenance::force_close_window($reason)`: it TERM-signals the bot-turn
  and worker pids, polls (bounded grace: 5s, 0.5s interval) until both are
  confirmed dead — or the grace expires, then rolls over anyway so a wedged
  bot can never stall maintenance — with a re-entry guard against stacking
  grace periods. `Service::DailyMaintenance::open_bot_window` publishes the
  pids to the Maintenance object (progress callback → `bot_turn_pid`;
  next_tick → `bot_worker_pid`, since `Mojo::IOLoop::Subprocess` defers the
  fork) and its deadline timer delegates to `force_close_window`; the
  watchdog does the same. Server-side fencing covers requests already in
  flight: bot logins are tagged with the current bot-window epoch
  (`bot_window_opened_at`; 0 outside any window) in
  `Controller::Sessions::_build_session`, and the authenticated-route gate
  in `MagicMountain.pm` rejects a stale-epoch session with HTTP 503.
  Human sessions and bots outside any window (epoch 0 — manual `bot-turn`,
  `Command::simulate` in-process agents) are unaffected. Bonus fix found
  while testing: the subprocess completion callback called the
  nonexistent `Mojo::IOLoop->cancel` (class method) — pre-P1.3 this threw,
  so a normal window finish never rolled over and always fell through to
  the watchdog; now `Mojo::IOLoop->remove`. Tests: `t/maintenance.t` P1.3
  subtest (real IOLoop; forked stand-in bot killed before rollover),
  `t/maintenance_window_deadline.t` (wedged subprocess, deadline path),
  `t/bot_window_fence.t` (epoch tagging, 503 after rollover, fresh-epoch
  re-login, human parity). Full suite 77 files / 887 tests green.

- [x] **P1.4 — Fix or delete `Bot/SellPolicy.pm:6` `faction_loyalist`.**
  **[verified]** Compares `$cust->{faction}` — a key that never exists
  (customers carry `faction_id`; `Customer.pm` columns confirm). Broken in
  either direction, and currently dead content (no profile selects it).
  Decide: fix the key + wire a profile (pairs with gameplay D2), or delete.
  Also root-cause `bin/check_loyalist_balance` returning all zeros before
  trusting any of its output.
  **Done 2026-12-08 — fixed key; wiring deferred to the D2 proposal.**
  Root cause of the all-zeros output confirmed by reproduction and code
  path: the policy key regressed from `faction_id` (correct at
  introduction, 0684ca9, 2026-06-22) to `faction` in the HTTP-agent
  refactor (a34c048, 2026-07-19), so loyalists rejected every customer —
  zero offers, zero sales, structurally. One-line fix plus unit tests in
  `t/bot_sell_policy.t` (match/mismatch/missing-key/default, written
  first and verified failing). `bin/check_loyalist_balance` now produces
  real per-faction numbers. Historical note recorded: the 2026-07-27
  commit that unwired loyalists ("accept any faction, not just
  syndicate") measured engagement with the bug present, so its evidence
  is contaminated; re-measuring the archetype with the fixed policy
  belongs to the D1+D2+D3 gameplay proposal (user decision 2026-12-08:
  fix now, no bots.yml profile yet).

- [x] **P1.5 — `Activity/Prospecting.pm:119` upcycling instability quirk.**
  **[verified]** Subtracts the full upcycling *skill level* from initial
  instability instead of the effect-table value (table says 0 except L4), so
  L1–L3 artifacts silently start 1/2/3 less unstable. Either fix to match
  the table or document as intended and correct the docs.
  **Done 2026-12-07 — fixed to match the effect table.** Actual behavior
  was narrower than the original write-up: the truthy guard on the table
  value blocked L1–L3 entirely, so the only real deviation was L4, which
  subtracted 4 instead of the table's 1. Failing test written first
  (`t/activity_prospecting.t`: srand(4) → roll 5, asserts instability 4 =
  5 − table value 1; old code gave 1), plus L1–L3 contract tests pinning
  "no reduction below L4". Fix: subtract the effect-table value; dead
  `$upcyc` var removed. **Conflict noted for veto:** `docs/TUNING.md:170`
  had documented the buggy behavior ("initial instability reduced by
  upcycling level") — corrected to match the table, since skills.yml is
  the machine-readable contract the code reads, the L4 description says
  only "reduces initial artifact instability", and the old code was
  internally inconsistent (guarded on the table value, subtracted the
  level). Gameplay impact: L4 upcycling artifacts now start up to 3
  instability higher than before. If you'd rather keep −4 as intended,
  revert the one-line fix and restore the old TUNING.md line.

## P2 — Fix the bad abstractions (the user's core suspicion — confirmed)

The pattern across chunks 03/04/05: **no single owner for a decision**, so
each decision got reimplemented wherever it was first needed. Concretely:

- [x] **P2.1 — One owner for AP costs and availability rules.** **[verified]**
  AP thresholds are hardcoded independently in `Navigation.pm:89-107`,
  `Idle.pm:14-15`, `Suggestion.pm`, `Controller/Pawn.pm:36-44`,
  `Controller/Shed.pm:33`; the three activity controllers each reimplement
  `_activity_action` with **divergent guards** (Market.pm:87-121,
  Prospecting.pm:71-104, Pawn.pm:64-96); and the AP default is split-brained
  — config says 20 (`MagicMountain.pm:68`) while ~6 fallback sites say 15
  (`Character.pm:41,51`, `DailyMaintenance.pm:30`, `SeasonManager.pm:81,168`,
  `RandomEvents.pm:155`, `simulate.pm:138`). Move costs into the Action
  definitions / a single Activity dispatch path; kill the `// 15` fallbacks;
  add a test per guard so divergence fails loudly.
  **Done 2026-12-08 — single owners + shared dispatch path.**
  (A) AP default: `config->{default_action_points}` is the sole owner; all
  `// 15`/`// 20`/`// 99` fallbacks deleted (SeasonManager, DailyMaintenance,
  RandomEvents, MarketVisit refund cap, add_bot); `simulate.pm` now uses the
  config value too — sims previously measured a different AP economy (15)
  than production (20). `Model/Character` gained `AP_MAX_FALLBACK` used only
  inside its own validate/validate_save. (B) AP costs: the transitions table
  is the single source; `Activity` gained `action_for`/`ap_cost_for`/
  `check_ap`/`effective_ap_cost`, and `Prospecting::begin_ap_cost` owns the
  season-modified entry cost. Read sides (Navigation tabs, Idle screen,
  Suggestion) and handler guards all derive from it — Navigation now honors
  the season modifier it previously ignored (hardcoded 2). (C) Guards: one
  shared `Controller::_activity_action(%opts)` replaces the three copies;
  the one-activity-at-a-time guard (previously Pawn-only) now protects
  Market and Prospecting against silently orphaning an in-flight activity;
  Market/Prospecting also gained the session-expiry-checked character
  lookup (raw `session('playerId')` bypassed it before). Pawn's lazy-create
  preserved via `lazy_create_action => 'offer'`. New `t/ap_ownership.t`
  (12 subtests): cost derivation, season modifiers, read/write boundary
  agreement, and per-guard rejection with no-orphan/no-AP-spend assertions.

- [x] **P2.2 — Retire or complete `MagicMountain::Action`.** **[verified]**
  12-line class declaring six fields; `requirements`, `executor`, `logger`,
  `description` have zero usages; dispatch only consults transitions
  membership. Either delete the dead fields or finish the eligibility
  abstraction — a half-built action system is worse than none.
  **Done 2026-12-08 — retired the dead fields.** Zero-usage confirmed
  across lib/, t/, and content/ (actions are built in code, never from
  YAML). The class keeps `id` + `ap_cost` and is documented as the
  transitions-table entry type — the single source of truth for action
  identity and AP cost (which P2.1 gave real read-side consumers).
  Completing the eligibility abstraction was rejected as speculative:
  no caller needs `requirements` today, and if gameplay D3 ever wants
  eligibility rules they get a deliberate design, not resurrected dead
  fields. A header comment in Action.pm records the decision (including
  the load-bearing stringification contract), and GAME_ARCHITECTURE.md §4
  gains the missing Action row — plus a fix to the malformed
  Helper::ActivityValueLabel row (misnamed; purpose text sat in the
  "Must NEVER Hold" column).

- [x] **P2.3 — Split `Activity/MarketVisit.pm` (1,248 lines).** **[verified]**
  The repo's gravity well. `_do_sale` (:946-1211) contains two near-parallel
  ~120-line sale paths duplicating scrap/score mutation, faction influence,
  disposition recording, and transcript writes. Extract negotiation rules
  into a service with the activity as thin dispatcher. **This is also the
  prerequisite for gameplay D2** — you cannot safely rebalance an economy
  whose rules live in one 1,248-line class.
  **Done 2026-12-09 — `Service::Market` owns the bazaar economy rules.**
  New 417-line service (`lib/MagicMountain/Service/Market.pm`): customer
  construction, budget rolls, negotiation/sale settlement (`settle_sale` is
  the single settlement brain), pressure state, and view-model rules. Pure
  computation — zero setCol/save/delete, `factions` passed explicitly,
  `has app => sub { die "app is required" }`. `Activity::MarketVisit` is a
  thin dispatcher (~1,009 lines) owning phases, AP, persistence, and
  transcript via `_log_event`; thin delegation wrappers kept for test
  compatibility. RNG-order contract: `roll_base_budget()` drawn BEFORE the
  portrait draw (budget `rand(30)` precedes portrait), passed into
  `build_customer` as `base_budget` — verified baseline-equal. New
  `t/service_market.t` + existing market suites green (46 market tests,
  full suite 1,178 tests at the time). Coverage: Service::Market 94.7%
  stmt / 100% sub.

- [x] **P2.4 — Pull controller overreach back into services.** **[verified]**
  `Sessions.pm` (395 lines) holds auth policy incl. `_clear_nav_state`
  mutating a character (:329); `Market.pm:40-45` maps irritation → portrait
  moods and mutates customer state on GET; `Shed.pm:69-71,108-110` duplicates
  a banned-trait loop; `Game.pm:38-53` re-resolves pending activity by raw
  table switch; `Prospecting.pm:22-33` renders an inline HTML heredoc;
  `SeasonRecord.pm:65-70` (a model) generates random event content;
  `RandomEvents` effect handlers mutate live characters/seasons directly
  (:116, :158, :213-216). Each is a small extraction; do them behind the
  revived CI web tests (P0.1).
  **Done 2026-12-09 — all seven sites extracted or deleted.**
  1. **Sessions**: `Service::Authentication::end_session($player_id)` owns
     session teardown (session record delete + character `current_view`
     clear); `destroy`/`logout` are thin (call it, add audit event, then
     transport). `_clear_nav_state` deleted.
  2. **Market view rules**: `Service::Market` gains `portrait_mood`,
     `faction_icon_url` (URL base passed in — no url_for in services), and
     `budget_reveal`; `MarketVisit` keeps thin delegations next to
     `budget_pressure_state`; `Controller::Market::show` rewired.
  3. **Shed**: banned-trait loop extracted as
     `PawnCalculator::item_is_banned($behaviors, $lookup)`; `has_banned_items`
     and both Shed item-view helpers use it (helpers became controller
     methods to reach the calculator).
  4. **Game.pm**: the `activityPhase`/`active_phase` stash was dead —
     produced, stashed, consumed nowhere (templates/JS/tests all clean).
     Deleted the raw-switch block and the stash; no extraction needed.
  5. **Prospecting**: inline event-choice heredoc moved to
     `templates/prospecting/event_choice.html.ep`.
  6. **Season recap**: new `Service::SeasonRecap::build_report` owns the
     report builder (moved verbatim, incl. the `_archived_player_count`
     fallback); `Controller::Season::recap` calls the service; the
     `SeasonRecord` model is slimmed to columns. New `t/service_season_recap.t`
     (5 subtests) covers dominated/fragmented markets, rank-band fallback,
     and logger wiring; `t/season_recap.t` web tests unchanged and green.
     Note: faction-event sections are still regenerated randomly per recap
     visit (behavior preserved); the durable fix is storing them at
     finalization — candidate for P3 discussion.
  7. **RandomEvents**: persistence contract documented in the service
     header (handlers mutate live objects, never persist; callers save —
     MarketVisit/Prospecting begin+resolve, DailyMaintenance run_day).
     Market-visit events verified to use only `scrap_delta` (no lost
     customer-hash mutation). Deleted the dead no-op `apply_effects` call in
     `DailyMaintenance` (draw() returns a summary hash with no `effects`
     key; effects are already applied inline in draw).
  **Bonus fix — `Model` load-cache address-reuse bug (flake root cause).**
  The first `make ci-check` after this work failed once in
  `t/advisories_suggestion.t` (climate_finds advisory missing). Root cause
  was pre-existing and unrelated to P2.4: the load cache (`%_mtime_for`,
  `%_deferred_for`) is keyed by the table hashref's memory address and
  entries outlived the table. A throwaway model would write a file and die,
  leaving a dangling mtime:size entry; a fresh model whose table landed on
  the freed address matched it for an unchanged file and skipped the read —
  empty table, silent no-op in `set_climate`, missing advisory. Fixed by
  giving every cache entry a weak reference to its table (dead table ⇒
  stale entry ignored); `flush` semantics preserved (no-op when not
  deferred). Regression test in `t/model.t` runs the reproducer in a child
  process (fresh heap): old code exits 1 at trial 2 ("saw 0 rows"), fixed
  code passes 200/200. Advisories test stable over 10 consecutive runs;
  full suite 81 files / 1,190 tests green; `make ci-check` exit 0.

- [x] **P2.5 — View models for templates; no app access, no rand().**
  **[verified]** `templates/pawn/broker.html.ep:15,30-34,43` reaches into
  `$self->app->pawn->content_data`, picks flavor text with unseeded
  `int(rand())` per render, and decides button visibility via
  `has_banned_items()` — a game rule in a template. The pawn activity should
  hand the template a finished view model (this exact leak was independently
  found by the October `.arch-review` and never remediated).
  **Done 2026-12-08 — `Activity::Pawn::broker_view` owns the view model.**
  New method returns `{state, message, deal, can_offer_next}`: state
  selection (closed / ap_exhausted / result / idle), flavor-text picking
  (via the activity's existing `_pick_flavor`, so it goes through the app
  RNG — seeded in tests/sims — instead of template-side `rand()`), and the
  "Offer Another" button rule (delegated to `PawnCalculator::has_banned_items`,
  the rule's actual owner). The template now renders the stash blindly;
  `Controller::Pawn::show` shrank to character resolution + transport
  choice. JSON path keeps its historical shape (`ok`/`pawn_closed`/
  `pawn_ap_exhausted`/`deal`) for `Bot::Agent`. Dangling/foreign
  `pending_activity_id` falls back gracefully instead of crashing.
  New `t/pawn_broker_view.t` (9 subtests) covers every state, result-wins-
  over-exhaustion ordering, `can_offer_next` stock tracking, fragment
  rendering per state, and the JSON contract.

- [x] **P2.6 — Table-access ban violations.** **[verified]** Direct
  `delete $self->table` + `_saveTable` with an inline apology comment at
  `Pressure.pm:52`; same pattern at `DailyMaintenance.pm:40`,
  `SeasonFinalizer.pm:32`. Add proper model methods or a documented, tested
  exception — and extend `t/architecture.t` to enforce mechanically.
  **Done 2026-12-08 — public `delete_many` + mechanical gate.**
  Scope correction: the review's line numbers for `DailyMaintenance.pm:40`
  and `SeasonFinalizer.pm:32` are stale — both sites are read-only
  `keys %{ $model->table }` iteration, which is the AGENTS.md-sanctioned
  batch pattern, not a violation. The only real violation was Pressure.pm's
  purge. Added `Model::delete_many(@ids)` (one write, unknown ids ignored,
  returns count removed; tested in `t/model_delete.t` including disk
  persistence), rewired Pressure.pm's purge to it, and extended
  `t/architecture.t` with three per-file checks over all 86 lib files: no
  direct row deletion, no direct row assignment, no `_saveTable` calls
  outside `MagicMountain/Model*` (sole exception: Activity.pm's documented
  store delegation). Gate verified red on the pre-fix Pressure.pm, green
  after. New `t/model_pressure.t` covers the purge side-effect (stale,
  fully-consumed, partially-consumed, cross-faction isolation) — previously
  untested. Docs: AGENTS.md Model Usage table + Banned section,
  GAME_ARCHITECTURE.md §4 Base Model Constraints.

## P3 — Gameplay rework **[design — plan first]**

Evidence: `04b-gameplay-synthesis.md`. The push loop's dominant policy is
one sentence ("push until stage leaves stable, then stop") because collapse
risk is exactly 0 inside the stable band and ≤14% until ratio ≈0.71; the
market negotiation layer is dead content (89% send-away, 17% counter
acceptance, stand_pat used once in 6 seasons); score spread is dominated by
policy choice (~240 pts between profiles vs ~84 typical top-2 gap).

- [ ] **P3.1 — Design proposal: push-loop tension (D1).** Give the stable
  band risk or diminishing returns, or cost pushes. Testable with
  `bin/run_sims` before committing content. Success criterion: no single
  policy dominates; close-call rate rises.
  **Proposal drafted 2026-12-09** in `docs/proposal_push_market_choice.md`
  (D1 section: base-risk + diminishing-gains options, sim-gated).
  **APPROVED 2026-12-09: both levers** (base risk + diminishing gains),
  config-gated, sim-picked values. The push-physics fence is lifted for
  this work.
- [ ] **P3.2 — Design proposal: make negotiation reachable (D2).**
  Faction loyalty on, match/non-match gap closed, budget revealed as a skill
  reward. Depends on P2.3. Success criterion: counter acceptance and
  stand_pat usage rise; send-away <50%.
  **Proposal drafted 2026-12-09** in `docs/proposal_push_market_choice.md`
  (D2 section: loyalty flip + fixed `faction_loyalist` wiring, gap-closing
  options, budget-as-skill-reward).
  **APPROVED 2026-12-09:** gap-closing sim-decided between multiplier raise
  and side benefit; budget reveal is band-then-number (selling L2 → band,
  L3+ → exact).
- [ ] **P3.3 — Content: choice events (D3).** The `resolve_event` machinery
  is built and tested; zero content uses it. 3–4 choice events would add a
  decision layer at near-zero code risk. Cheapest high-value gameplay item.
  **Proposal drafted 2026-12-09** in `docs/proposal_push_market_choice.md`
  (D3 section: 3–4 events with YAML schema; code work ≈ zero).
  **APPROVED 2026-12-09:** roster kept (all four events).
  **IN PROGRESS 2026-12-09** — implementation-time realignment (user-
  approved, recorded in the proposal's D3 DECISION blockquote): events must
  fire *alongside* the action per `docs/Events_v2.md` §2, not replace it, so
  the "code work ≈ zero" estimate no longer holds. Done: prospecting
  realigned + walkthrough updated (commit `e66da11`); passive-event effects
  on the drawn artifact now actually apply; `resolve_event` keeps the
  activity alive. Remaining: market-pool realignment (customer-before-event
  draw, `resolve_event` handler + `/market/resolve_event` route + controller
  pending-event branch + negotiation overlay/reveal rendering), the
  `budget_reveal` effect for the appraiser's-tip event, bot updates
  (`_prospect_phase` choice branch must not call `continue` after resolve;
  `_market_phase` needs market choice resolution via `choice[0]`), D3
  content YAML (note: choices require `label`, not `text`; the global-pool
  "mountain's mood" event needs a placement decision — the global pool never
  fires and its ctx has no `char`, so choice events there are
  unresolvable as-is), plus tests and sim baseline (`bin/run_sims --seeds
  1-5`) before/after.
- [ ] **P3.4 — (Optional, bigger) AP-per-push economy (D4).** Most invasive;
  only with a full design proposal.

## P4 — Test suite diet (do after P0/P2 land)

- [ ] **P4.1 — Shared fixture builder (`TestWorld`).** 71/76 files create
  tempdirs and re-derive the world; login boilerplate in 15+ web tests. One
  builder (app + account + character + season) collapses the cost.
- [ ] **P4.2 — Merge redundancy clusters.** Season lifecycle: 7 files →
  2–3. Market visit: 5 → 2–3. Sessions/auth: 5 + boilerplate → 2–3. Shed/
  decay: 4 → 2. Bot maintenance/rollover: 5 → 2.
- [ ] **P4.3 — Ban internals access in tests.** ~90 call sites reach private
  `_` methods, ~25 touch `->table` (AGENTS.md forbids both). Migrate to
  public API or delete with the code they probe; enforce in
  `t/architecture.t`.
- [ ] **P4.4 — Replace statement-coverage theater with behavior gates.**
  Keep 85% statement coverage as a floor if desired, but add: mutation
  sampling on core economy modules (PawnCalculator, MarketVisit pricing,
  Prospecting push math), and a CI-enforced rule that every historical bug
  gets a regression test (start with P1.1/P1.2).
- [ ] **P4.5 — Make the budget gate real.** Absolute target + per-file
  timings committed; re-record baseline after the diet; fail (not warn) on
  regression.

## P5 — Process & docs

- [ ] **P5.1 — CI enforces what the docs claim.** Add perlcritic,
  verify-coverage (or a stated, deliberate reduction of it), and the test
  budget to `.github/workflows/test.yml`. Today CI = prove + walkthrough
  while AGENTS.md documents a much higher bar.
- [ ] **P5.2 — Doc diet.** `GAME_ARCHITECTURE.md` is 128 KB; `docs/` has
  three tone guides, three events docs, two dominance proposals, a drift
  report overlapping the architecture doc, an empty `plans/`. For an
  LLM-assisted workflow every oversized doc is a context tax. Target: one
  mechanics doc, one architecture doc, one tuning doc; archive the rest.
- [ ] **P5.3 — Fix doc drift on core constants.** POD says session timeout
  60 / AP 15; code uses 30 / 20. `docs/TUNING.md` says skill costs 10/25/50;
  code uses 100/250/500/1000. A stale tuning doc is worse than none.
- [ ] **P5.4 — Review findings must land.** The October `.arch-review`
  pipeline produced ~80 modules of findings and open questions, then stopped
  at dry-run synthesis; nothing was tracked. Give every review a mandatory
  action-item landing step (this document is the model).
- [ ] **P5.5 — Housekeeping.** Root scratch files (`arch-violations.md`,
  `scan_instructions.txt`, `howto-deligate.md`, `.pi/`) — commit, archive,
  or gitignore deliberately.

---

## Suggested sequencing

1. **P0.1–P0.4** (one session): revive CI web coverage, kill dead/broken
   tests, quiet logging. Everything after this is verifiable.
2. **P1.1–P1.5** (one session each): verified bugs with regression tests.
3. **P2.1, P2.2, P2.5, P2.6** then **P2.3, P2.4**: abstractions in
   dependency order (constants first since everything touches them;
   MarketVisit split last since it's the biggest).
4. **P3 design proposals** in parallel with P4 — you approve D1/D2/D3 as
   plans, sims measure before content ships.
5. **P4, P5** as capacity allows; P5.1 is cheap and should not wait.

## What this review deliberately did NOT do

- No code changes (investigation only; working tree untouched except
  `docs/review/`).
- No gameplay changes — D1–D4 are proposals awaiting your design decisions.
- The `./data/` live directory was never touched; all sims ran in tempdirs.