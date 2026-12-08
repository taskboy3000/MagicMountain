# 03a — Architecture Map: Bad Abstractions Inventory

Fact-map of the codebase as of 2026-12-07. Scope: every `.pm` under `lib/`,
templates, docs, and the architecture doc. Observations only — no
recommendations, no prioritization. Line counts from `wc -l`.

---

## 1. Full lib inventory (86 files, 12,338 lines)

### 1.1 App class

| File | Lines | Responsibility | Callers |
|---|---|---|---|
| lib/MagicMountain.pm | 786 | App subclass: accessor wiring, defaultConfig, buildRoutes (~480–635), YAML content helpers, shared-activities table injection (:179/:192/:303), url_for override in base Controller | Mojolicious bootstrap |

### 1.2 Controllers (22 files, 1,990 lines)

| File | Lines | Responsibility | Notes |
|---|---|---|---|
| Controller/Sessions.pm | 395 | Login/logout/signup, remember-me, bot tokens | Largest controller; auth flow logic inline |
| Controller/Nav.pm | 187 | Tab/view resolution | Delegates to Service::Navigation |
| Controller/Shed.pm | 175 | Shed listing/filtering | Builds view models in controller (`_item_view`, `_enriched_items`, `_apply_filters`); banned-trait loops duplicated at :69-71 and :108-110; `pawn_ap_exhausted` AP rule at :33 |
| Controller/Market.pm | 126 | Market show + action dispatch | Mood→portrait mapping + irritation thresholds :40-45; mutates customer on GET (`last_sale`/`last_message` cleared + saved :28-34); duplicated no-activity guard :96-104 |
| Controller/Game.pm | 122 | Main game screen (JSON+HTML) | Delegates views to CharacterView; `_unit_status` loads YAML via `state` :116-120 |
| Controller/Prospecting.pm | 109 | Prospecting show + dispatch | Inline HTML heredoc template :22-33 |
| Controller/Pawn.pm | 101 | Pawn show + dispatch | AP-exhaustion rule :36-44; lazy `$pawn->create` :82 |
| Controller/Home.pm | 79 | Dashboard | Calls Suggestion service |
| Controller/Account.pm | 76 | Account settings | — |
| Controller/Result.pm | 71 | Action result page | Uses CharacterView::can_continue |
| Controller/OnboardingNotice.pm | 66 | Onboarding notices | — |
| Controller/Season.pm | 65 | Season recap | Calls `SeasonRecord::build_season_report` (model) |
| Controller/Skills.pm | 59 | Skill training | — |
| Controller/Leaderboard.pm | 56 | Rankings | — |
| Controller/Player.pm | 53 | Player roster | — |
| Controller/Factions.pm | 52 | Faction data | — |
| Controller/Admin.pm | 49 | Admin UI | — |
| Controller/Pvp.pm | 37 | PvP panel + apply | Thin; delegates to Service::PvP |
| Controller/Idle.pm | 32 | Idle-state actions | Hardcodes AP rules `$ap >= 2`, `$ap >= 1 && shed_count > 0` :14-15 |
| Controller/Orientation.pm | 27 | Orientation + dismiss | `dismiss` mutates char directly :17-21 |
| Controller/Reference.pm | 25 | Reference page | — |
| Controller/Crier.pm | 20 | Crier message | — |
| Controller/Root.pm | 8 | Redirect | — |
| Controller.pm (base) | 77 | Shared helpers: `_require_character`, `_active_activity_type`, `_render_action`, url_for override | — |

### 1.3 Services (14 files, 2,752 lines)

| File | Lines | Responsibility | Callers (verified by grep) |
|---|---|---|---|
| Service/RandomEvents.pm | 570 | Event pools, conditions, effects (handler closures) | Activities (prospecting/market) |
| Service/Dominance.pm | 461 | Faction climate/dominance computation + narrative | Season lifecycle, Factions controller |
| Service/PvP.pm | 270 | Pressure attacks, view building | Controller/Pvp |
| Service/DailyMaintenance.pm | 233 | Per-day decay/reset cycle | Maintenance.pm, Command/advance_day |
| Service/Authentication.pm | 204 | Login, tokens, sessions | Controller/Sessions |
| Service/SeasonManager.pm | 197 | ensure_season / ensure_character / create_season | Controller/Game, Command/create_season |
| Service/Navigation.pm | 183 | Tabs/views + AP-gating overrides | Controller/Nav |
| Service/Suggestion.pm | 155 | Dashboard suggestions | Controller/Home |
| Service/SeasonFinalizer.pm | 137 | Season archival | Command/end_season |
| Service/CharacterView.pm | 98 | Read-model views (prospecting/market/skills/shed) | Controller/Game, Controller/Result |
| Service/SkillTraining.pm | 57 | Skill XP application | Controller/Skills |
| Service/PawnCalculator.pm | 44 | Pure rule fns: seizure_chance, premium_multiplier, banned_trait_lookup, apply_smuggling | Controller/Pawn, Controller/Shed, Activity/Pawn |
| Service/AccountDeletion.pm | 38 | Account purge | Command/delete_account |
| Service/Navigation (see above) | — | — | — |

Note: `url_for` inside `lib/MagicMountain/Service/` — grep found **zero**
matches. No URL-construction violations in the service layer.

### 1.4 Activities (5 files, 2,337 lines)

| File | Lines | Responsibility | Notes |
|---|---|---|---|
| Activity/MarketVisit.pm | 1,248 | Full market negotiation state machine | Largest file in repo. `_do_sale` :946-1211 contains two near-duplicate sale paths: maxed-out branch :960-1064 vs normal branch :1066-1211 (scrap/score add, faction influence, disposition recording, transcript events each written twice) |
| Activity/Prospecting.pm | 697 | Draw/push/stop/event resolution | Skill weights, dominance biases, push instability math |
| Activity/Pawn.pm | 213 | Offer/dismiss/offer_next | AP deduction inline :53-55; seizure roll :57+ |
| Activity.pm | 167 | Base: dispatch, transitions, persistence delegation | `dispatch` :103-119 checks transitions membership + `can($action)` only |
| Model/Activity.pm | 9 | Store owner for activities.json | Persistence delegate |

### 1.5 Bots (8 files, 794 lines)

| File | Lines | Responsibility |
|---|---|---|
| Bot/Routine.pm | 365 | Phase orchestration: prospect→market→pawn→skill→pvp, all via `$self->agent->*` HTTP calls |
| Bot/Agent.pm | 85 | HTTP client: real login/POST against localhost:9000 with bot service token |
| Bot/SellPolicy.pm | 69 | Sell decision policy |
| Bot/PressurePolicy.pm | 67 | PvP decision policy |
| Bot/SkillPolicy.pm | 63 | Skill training policy |
| Bot/PawnPolicy.pm | 40 | Pawn decision policy (composition engine) |
| Bot/PushPolicy.pm | 35 | Push/stop policy |
| BotName.pm | 30 | Random name generator (standalone, top-level) |

Bots and humans share the exact same code path: bots are HTTP clients, so
every bot action traverses the same controllers/activities as a human.
Decision logic is entirely in Routine + 5 policy files; no bot-only
server-side branches except `is_bot` flags recorded in transcripts and
`Game.pm` showing/hiding orientation (`$char_model->getCol('is_bot')`).

### 1.6 Models (16 files, ~1,470 lines + Model.pm base)

| File | Lines | Notes |
|---|---|---|
| Model.pm | 676 | Base ORM; ~365 lines are POD. Package-level state keyed by table refnum (`%_mtime_for`, `%_deferred_for`). get() returns row copy; batch pattern setCol+sync_row+save_table |
| Model/SeasonRecord.pm | 182 | `build_season_report` :15 — assembles recap sections; hardcoded `my $seasonPlayers = 5` :119 with `# this is an existing bug` :116; generates random events :65-70 (`# Why is this random?`) |
| Model/Pressure.pm | 72 | Direct `delete $self->table->{...}` + `$self->_saveTable` with comment `# ok: model violation for performance` :52 |
| Model/Character.pm | 72 | Invariants in validate/validate_save (score never decreases, AP/scrap/skill ranges) |
| Model/BrokersCache.pm | 49 | Cache model |
| Model/Transcript.pm | 46 | — |
| Model/Session.pm | 44 | — |
| Model/ShedItem.pm | 85 | apply_daily_decay |
| Model/AuditLog.pm | 30 | — |
| Model/Account.pm | 20 | — |
| Model/Season.pm | 18 | — |
| Model/ArtifactDisposition.pm | 13 | Immutable record |
| Model/FactionSnapshot.pm | 11 | Immutable record |
| Model/Activity.pm | 9 | Store delegate |

Forbidden-access grep results (`->table` outside Model*.pm and MagicMountain.pm):
- `Service/DailyMaintenance.pm:40` — `keys %{ $shed->table }`
- `Service/SeasonFinalizer.pm:32` — `keys %{ $app->shed->table }`
- `MagicMountain.pm:179/192/303` — intentional shared-table injection
- `Model/Pressure.pm:52` — self-violation with apology comment

`_saveTable` outside Model.pm: only `Activity.pm:126-133` (delegation to
store, documented) — no other callers.

### 1.7 Commands (15 files, 1,846 lines)

| File | Lines | Responsibility | Overlap |
|---|---|---|---|
| Command/report.pm | 791 | Transcript stats aggregation (risk/market/economy/PVP sections, human + LLM output) | Read-only analysis; does not duplicate Activity logic but is 2nd-largest file |
| Command/simulate.pm | 257 | Dev/test: full bot season in tempdir | Builds its own season/models inline (:56-84) instead of SeasonManager; explicitly carved out in AGENTS.md |
| Command/init.pm | 128 | Data dir bootstrap | — |
| Command/bot_turn.pm | 100 | Bot turns via HTTP (production path) | — |
| Command/list_accounts.pm | 90 | — | — |
| Command/create_season.pm | 84 | Season creation | Duplicates SeasonManager::create_season label-numbering logic (:43-53 vs SeasonManager.pm:45-53); repoints old chars inline :71-79 |
| Command/add_bot.pm | 80 | — | — |
| Command/delete_account.pm | 69 | — | — |
| Command/advance_day.pm | 57 | Day rollover | Spawns bot-turn subprocess via IPC::Open3, then calls `$maint->on_maintenance` |
| Command/activity.pm | 60 | — | — |
| Command/disable_account.pm | 36 | — | — |
| Command/reset_token.pm | 27 | — | — |
| Command/create_account.pm | 26 | — | — |
| Command/migrate_tokens.pm | 22 | — | — |
| Command/end_season.pm | 19 | Thin wrapper over SeasonFinalizer | — |

### 1.8 Support modules

| File | Lines | Responsibility |
|---|---|---|
| RateLimiter.pm | 177 | IP + name attempt throttling (12 subs) |
| Crier.pm | 160 | Crier message selection |
| Maintenance.pm | 140 | Window scheduling, rollover, catch_up |
| Customer.pm | 41 | Customer value object (URL fields injected by controller) |
| Artifact.pm | 25 | Artifact value object; `stage_badge_css` carries `# Fix me later` comment |
| Helper/ArtifactValueLabel.pm | 31 | Value→tier label; package-level `$gCache` |
| Action.pm | 12 | Action descriptor (see Observations #7) |

---

## 2. Templates (40 files, 844 lines)

Largest: pvp/panel.html.ep (72), components/salvage_ledger.html.ep (71),
orientation/show.html.ep (70), market/negotiation.html.ep (53),
season/recap.html.ep (52), pawn/broker.html.ep (49).

No giant templates (max 72 lines). Conditional/loop logic exists in 14
templates but is presentational only: e.g. salvage_ledger.html.ep:21 computes
a banned-trait match (`grep { my $t = $_; grep { $t eq $_ } @$cpt }`),
:47-58 chooses label strings ('PAWN'/'BANNED'/'Offer'); pvp/panel.html.ep:61
filters actions by `data-target-id`. No navigation logic, no URL
construction, no game-rule computation found in templates. The only
template-like HTML outside templates/ is the inline heredoc in
Controller/Prospecting.pm:22-33.

---

## 3. Docs

- `GAME_ARCHITECTURE.md` — 128 KB, 10 top-level sections + ~50 subsections
  (concept, loop, two-phase design, module boundary table §4 at :269, data
  model §5, mechanics §6, factions §7, maintenance §8, activities §9,
  controllers §10). §4 boundary table and §9 activity contract are the
  mechanically-relevant parts; §6.9 "Black Market" heading sits between
  §6.7 and §6.8 (numbering out of order).
- `docs/` — 27 files, ~301 KB. Overlaps: three tone guides (Tone Guide.md,
  ToneGuideForFactions.md, ToneGuideForPB3K.md); three events docs
  (Events.md, Events_v2.md, events_design_questions.md); two dominance
  proposals (proposal_factional_dominance.md, proposal_mountain_dominance.md);
  `architecture-drift-report.md` (22 KB, Oct 5) overlaps GAME_ARCHITECTURE
  content; `docs/plans/` is empty. `VERIFY_REPORT_bot_skill_pvp.md` is a
  dated verification artifact.
- `arch-violations.md` (repo root, Nov 20) — claims spot-verified this pass:
  DailyMaintenance.pm:40 table access ✓; SeasonFinalizer.pm:32 table access ✓;
  Pressure.pm:28-53 direct table delete + _saveTable ✓ (with "ok: model
  violation for performance" comment); RandomEvents.pm:116 `add_scrap` on
  char ✓, :158 `setCol('action_points')` ✓, :213-216 season
  `setCol('daily_modifiers')` ✓; Navigation.pm:89-107 AP-gate rules ✓
  (prospect needs 2 AP, pawn/bazaar need 1 AP — hardcoded here, again in
  Idle.pm:14-15, and again in Suggestion.pm).
- `.arch-review/` — prior review run artifacts (Oct): modules/, findings/,
  synthesis/, questions.md (28 KB), run.log. References to removed-class
  era ("pre-6428b42 ValueTier era") in questions.md:39.

---

## 4. Observations

1. **MarketVisit.pm is the repo's gravity well (1,248 lines).** All market
   game rules — faction weighting, dynamic multipliers, loyalty bonuses,
   budget pressure, sale resolution, disposition recording, transcript
   narrative — live in one activity class. `_do_sale` (:946-1211) contains
   two parallel ~120-line sale paths (maxed-out :960-1064, normal
   :1066-1211) that duplicate scrap/score mutation, faction influence
   updates, disposition recording, and transcript writing.

2. **AP-threshold rules are hardcoded in at least four places.**
   Navigation.pm:89-107 (prospect ≥2, pawn/bazaar ≥1), Idle.pm:14-15 (same
   constants), Suggestion.pm (compares against `$prospect_cost` from
   config), Controller/Pawn.pm:36-44 (`$ap <= 0` exhaustion) and
   Controller/Shed.pm:33 (`pawn_ap_exhausted`). No single owner of "what
   does an action cost / when is it available."

3. **Services mutate domain objects directly.** RandomEvents.pm effect
   handlers call `$ctx->{char}->add_scrap`, `setCol('action_points')`
   (:158), and mutate season `daily_modifiers` (:213-216) rather than going
   through model/service APIs; SeasonRecord.pm:65-70 generates random event
   content inside a model; SeasonRecord.pm:116-120 contains a known bug
   (`$seasonPlayers = 5` hardcoded, comment `# this is an existing bug`).

4. **Model-table access violations outside model classes.** DailyMaintenance.pm:40
   and SeasonFinalizer.pm:32 iterate `keys %{ ...->table }`; Pressure.pm:52
   deletes directly from `$self->table` and calls `$self->_saveTable` with an
   inline apology comment. MagicMountain.pm:179/192/303 injects one shared
   activities table into three activity models — the "three models, one
   file" topology is deliberate but makes the Model/Activity split a
   persistence shim rather than a domain boundary.

5. **Action.pm is a mostly-dead abstraction (12 lines).** Fields `id` and
   `ap_cost` are used (transitions tables; `_log_event` reads
   `$a->ap_cost`), but `requirements`, `executor`, `logger`, and
   `description` have zero references anywhere in lib/ (grep-verified).
   Dispatch (Activity.pm:103-119) uses only transitions membership and
   `can($action)`. The overload stringifies to `id`.

6. **Controller duplication: three near-identical `_activity_action`
   implementations.** Market.pm:87-121, Prospecting.pm:71-104, and
   Pawn.pm:64-96 each re-implement session→char lookup, pending-activity
   resolution, eval-wrapped dispatch, and 409 error rendering, with small
   behavioral differences (Market.pm has a duplicated no-activity guard at
   :96-104; Pawn.pm has a different-activity guard and lazy create).

7. **Controllers own view-model and rule logic in several places.**
   Market.pm:40-45 maps irritation ≤1/≤3 to happy/neutral/mad portrait URLs
   (game-rule thresholds in a controller) and mutates customer state on a
   GET request (:28-34 clears last_sale/last_message then saves).
   Shed.pm builds item views, filters, sorts, and duplicates the
   banned-trait grep loop (:69-71 vs :108-110). Game.pm:38-53 re-resolves
   the pending activity by loading the shared table and switching on type
   instead of using `_active_activity_type`. Game.pm:116-120 `_unit_status`
   reads a YAML file through a `state` variable inside the controller.

8. **Sessions.pm (395 lines) mixes HTTP plumbing with auth policy.**
   Remember-me cookie read/write/refresh (:14-21, :290-327), bot service
   token handling (:23), session bookkeeping, and `_clear_nav_state`
   (:329, invoked at :376/:387) which mutates the character's nav state
   directly from the controller. destroy and logout paths are near-duplicates
   around :373-393.

9. **Bots are pure HTTP clients — one code path, two front doors.**
   Bot::Agent performs real logins/POSTs against localhost:9000; Routine.pm
   drives phases through the same controllers humans hit. Consequence: bot
   decision quality is bounded by policy files, but bot *turn mechanics*
   (AP accounting, activity lifecycle) are only exercised through HTTP, so
   Command/bot_turn.pm depends on a running daemon (it constructs
   `http://localhost:$port` URLs). Command/advance_day.pm spawns bot-turn as
   a subprocess via IPC::Open3 and then runs maintenance in-process.

10. **Command layer duplicates service logic in places.**
    create_season.pm:43-53 reimplements SeasonManager's label-numbering
    regex loop (SeasonManager.pm:45-53) and repoints old-season characters
    inline (:71-79) instead of via a service; simulate.pm:56-84 constructs
    models and a season directly (documented as the dev/test carve-out).
    report.pm (791 lines) is a standalone analytics program — nearly as
    large as the app class — with its own aggregation, formatting, and
    ~130 lines of POD.

11. **Stale documentation in code.** MagicMountain.pm POD documents
    `session_timeout_minutes` as 60 while defaultConfig sets 30 (:60 vs
    :701); documents `default_action_points` 15 while code sets 20 (:68 vs
    :730). GAME_ARCHITECTURE.md §6.9 heading order is out of sequence
    (6.7 → 6.9 → 6.8). docs/ contains three overlapping tone guides, three
    events docs, two dominance proposals, and an architecture-drift-report
    that predates and overlaps GAME_ARCHITECTURE.md; docs/plans/ is empty.

12. **No leftover references to removed classes in lib/.** Repo-wide grep
    for `ValueTier|SeasonReport|ShedManager` matches only prose in
    `.arch-review/` and docs (historical), never code. `ShedManager.pm`
    appears only as a name in an old GAME_ARCHITECTURE.md layout listing
    (per .arch-review/modules note) — the module itself does not exist.

13. **Thin/degenerate abstractions (<30 lines).** Root.pm (8),
    Model/Activity.pm (9), Model/FactionSnapshot.pm (11), Action.pm (12,
    see #5), Model/ArtifactDisposition.pm (13), Model/Season.pm (18),
    end_season.pm (19), Crier.pm controller (20), Model/Account.pm (20),
    migrate_tokens.pm (22), Artifact.pm (25), Reference.pm (25),
    create_account.pm (26), reset_token.pm (27), Orientation.pm (27).
    Most are legitimate column-declaration models or thin CLI wrappers;
    Action.pm is the only one whose declared fields are mostly unused.

14. **PawnCalculator is a coherent pure-rule service (44 lines)** —
    seizure_chance, premium_multiplier, banned_trait_lookup,
    apply_smuggling — with no state and no persistence. By contrast
    RandomEvents.pm (570) and Dominance.pm (461) are grab-bag-shaped:
    RandomEvents mixes condition registries, effect handlers that mutate
    live domain objects, and event selection; Dominance mixes climate
    computation, saturation logic, and hardcoded narrative strings
    (`%MSGS` crier copy at :300+).

15. **Persistence topology is unusual but documented.** Activities are
    Model subclasses (Activity.pm:3); all three activity types share ONE
    activities.json table injected at MagicMountain.pm:179/192/303;
    Activity.pm overrides `get`/`create` to re-inject
    transitions/app/content_data/store on every instance (:135-165) and
    delegates `_saveTable` to the store (:126-133). Model.pm keeps
    package-level mtime/deferred-write state keyed by table refnum.
