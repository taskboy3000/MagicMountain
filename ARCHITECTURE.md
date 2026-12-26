# ProspectBoy 3000 — Architecture

Durable structure only. The codebase is the authority on current behavior;
where this document and code disagree, the code wins and this document is
a bug. Design rationale, rejected alternatives, future states, and open
questions live in `DECISIONS.md`. Agent conventions live in `AGENTS.md`.
Model columns: see each model's `columns` declaration and
`docs/GAME_MECHANICS.md` (data lifecycle). Tunables: `docs/TUNING.md`.

## 1. Game concept

Multiplayer seasonal push-your-luck. Prospect artifacts (2 AP) → push for
value (instability grows, collapse = total loss) → stop into the Shed →
sell to faction customers (1 AP/visit). ~30-day tournament seasons; score
is cumulative sale value and never decreases.

**Device fiction (design constraint):** the entire UI is the ProspectBoy
3000 (PB3K), a recovered field PDA. Every screen is a PB3K function; content
is written as dry, operational device documentation; empty states return 204.
Voice rules: `docs/ToneGuideForPB3K.md`, `docs/ToneGuideForFactions.md`.

## 2. Two-phase design

**Phase 1 — HTTP (player actions).** Thin controllers dispatch into
persisted activity state machines; activities own all game math and
persistence. See §4.

**Phase 2 — Daily maintenance (timer).** `MagicMountain::Maintenance` runs a
60-second recurring timer. At `end_of_day_hour` it opens a *bot window*:
spawns the `bot-turn` external command as a subprocess (the event loop stays
free to serve bot HTTP requests), schedules a deadline timer, and returns.
When the subprocess exits, the deadline fires, or the watchdog trips,
`force_close_window` TERM-signals the bot processes, polls a bounded grace
period until they are confirmed dead (or grace expires — a wedged bot can
never stall maintenance), then runs the day rollover under the
`in_maintenance` flag (write routes → HTTP 503). All close paths are
idempotent; `_rollover` no-ops once the flag is cleared. Bot sessions are
tagged with the bot-window epoch; stale-epoch sessions are rejected 503
(server-side fence for in-flight requests).

Rollover sequence (the `on_maintenance` callback — the single place where
day advancement lives): clear `daily_modifiers`/`global_event_text` →
increment `season.day` → refresh every character's AP to max → apply shed
decay (`Service::DailyMaintenance`) → reset per-faction `daily_intake`,
increment `days_since_purchase` → compute faction climate
(`Service::Dominance`) → draw a global event (`Service::RandomEvents`) →
generate the Town Crier message → snapshot factions → write transcript →
record `last_maintenance` → if `day > length`, finalize the season
(`Service::SeasonFinalizer`).

**Watchdog ordering (scar tissue):** the bot-window watchdog check must
precede the `next_run` gate in `dailyMaintenance`. `next_run` is advanced
when the window *opens*, so a stalled window would short-circuit before the
watchdog and wedge the server until restart. Reordering these two checks
silently disables recovery. Do not reorder.

**Route tiers during maintenance:** public read-only routes always allowed;
bot logins allowed during the window, rejected during rollover; human logins
rejected during both; all authenticated game routes rejected during rollover.

## 3. Module boundary table

The "must never" column is the invariant. Enforcement: **T** = checked by
`t/architecture.t` / `make verify`; **R** = reviewer agents
(`@arch-reviewer`, `@completion-checker`); **P** = prose only (no gate —
treat as review obligation).

| Module | Must NEVER hold |
|--------|-----------------|
| **Controller::*** | game rules, phase validation, artifact math, persistence orchestration, transcript writes, derived-state building, navigation policy (P; row access T) |
| **Activity (base)** | game math, artifact knowledge, YAML content interpretation (P) |
| **Activity::Prospecting** | market logic, shed offers, other players' data (P) |
| **Activity::MarketVisit** | prospecting logic, push math, bazaar economy rules — pricing/settlement owned by `Service::Market` (P) |
| **Activity::Pawn** | MarketVisit logic, faction standing, normal-customer state (P) |
| **Action** (transition-table value) | anything beyond `id` + `ap_cost` (P) |
| **Model (base rules)** | see Base Model Constraints below (T) |
| **Model::Character** | game math, artifact logic, mutation outside CRUD (P) |
| **Model::ShedItem** | game logic, decay math, faction rules (P) |
| **Model::Account / Session / Season** | game logic; per-player or character data (P) |
| **Immutable records** (`ArtifactDisposition`, `SeasonRecord`, `FactionSnapshot`, `AuditLog`, `Transcript`) | mutation after creation; reading to make game-state decisions (P) |
| **Service::Market** | persistence, character mutation, URL construction. Owns bazaar economy; returns deltas — callers apply them via model APIs (P) |
| **Service::RandomEvents** | character models, market/faction objects, transcript handles, persistence (P) |
| **Service::Dominance** | character data, market negotiation state, persistence (P) |
| **Service::PvP** | character mutation outside `apply_pressure`; market negotiation (P) |
| **Service::SeasonRecap / SeasonFinalizer** | recap: persistence writes, state mutation. Finalizer: character data except clearance API (P) |
| **Service::Authentication** | game logic, direct table access, URL construction, view assembly (P) |
| **Service::Navigation / SkillTraining / Suggestion / CharacterView / PawnCalculator / AccountDeletion** | game rules in Navigation/SkillTraining/Suggestion; persistence in Navigation/Suggestion; activity or market state in CharacterView (P) |
| **Bot::* policies** | activity dispatch, persistence (P) |
| **Bot (runner)** | in-process game logic or direct persistence — takes turns only via `bot-turn` over HTTP (P) |
| **Maintenance** | game math, artifact logic, character internals (P) |
| **Transcript** | game rules, account management; lifecycle belongs to the app class (P) |
| **Templates / JS** | game rules, URLs, navigation logic (AGENTS.md; partially T) |

### Base Model Constraints (all model subclasses)

- No `$self->app-><model>` / `$self->app-><activity>` — cross-model
  orchestration belongs in a service. (P)
- No `->save()` on any object other than `$self`. (P)
- No view assembly — return raw column values, no display-shaped keys. (P)
- No game rules (`if ($ap >= 2)`, cost/eligibility checks). (P)
- `validate()`/`validate_save()` may hold data-integrity conditions only
  (score non-decreasing, scrap non-negative, AP within max).
- `->table` is model-internal: no row delete/assign or `_saveTable` outside
  `MagicMountain/Model*`. Read-only iteration (`keys %{ $model->table }`)
  is allowed. (T)

### Activity constructor contract

A subclass receives: `file`, `app`, `content_filename`, `log`. It must
NOT receive a character, Market, Faction, Content, or transcript handle —
per-call arguments and method parameters only. The subclass declares
`transitions`, overrides `create()` (type/phase defaults, chain to SUPER),
and implements one handler per action.

## 4. Activity system

Activities are persisted state machines (rows in `activities.json`, linked
from `character.pending_activity_id`; deleted when the run ends). The base
class validates every dispatch against the `transitions` table before
calling the handler; handlers set `phase` directly and own persistence
(`$self->save`/`delete`, `$char->save`, FK updates, shed mutations).
Terminal outcomes delete the row and clear the FK. Illegal transitions are
hard `die`s — the game should never generate one; if it does, the caller is
the bug.

Controllers: resolve identity → load character → `begin_activity` (or
`get(pending_activity_id)`) → `dispatch($char, $action, %params)` → render
`$result->{view}` verbatim. Never inspect or filter the view hash.
Exception: activities with no `begin` transition (Pawn) may lazily
`create()` on first dispatch; the controller still must not invent a row
when a live non-matching activity exists.

Current activities: Prospecting (`idle → begin → processing →
{push, stop, resolve_event}`), MarketVisit (`idle → begin → negotiating →
{offer, send_away, accept_counter, stand_pat}`), Pawn
(`idle → {offer, dismiss}`).

Bots use the same `dispatch()` and the same transition table — the state
machine lives in the activity, not the route.

## 5. Bots

Bots take turns exclusively via the external `bot-turn` command
(`Command::bot_turn`), over HTTP against the running daemon. This is the
only production path; `Command::simulate` is a dev/test carve-out.
Deterministic turn order via `srand` seeded from season_id + day. Bot
decision logic is stateless policy objects (`Bot::PushPolicy`,
`Bot::SellPolicy`, `Bot::PressurePolicy`, `Bot::PawnPolicy`,
`Bot::SkillPolicy`) orchestrated by `Bot::Routine`.

## 6. Self-describing actions

JSON view-state responses include a `_self.actions` array
(`url`, `method`, `label`, optional `id`, `class`, `confirm`, `redirect`,
`disabled`, `data`). Clients never hardcode action URLs — buttons are
rendered from `actions` via `templates/components/action_buttons.html.ep`;
`data-*` keys convert camelCase → snake_case POST params. Nav tabs may
carry an `action_url` that auto-begins an activity. Navigation state is
server-authoritative (`GET /nav`); JS never computes tab state or builds
fragment URLs.

## 7. Key invariants

Game-design laws (not implementation details):

1. Prospecting and selling are separate activities; AP deducted at
   `begin`, non-refundable. Costs are configurable (`prospect_ap_cost`,
   market visit 1 AP) — see `docs/TUNING.md`; never hardcode.
2. Only the maintenance callback advances the season clock, refreshes AP,
   or applies decay. Controllers never roll over.
3. Active activity rows survive day rollover; discarded only at season
   finalization.
4. Score is cumulative sale value, never decreases. Scrap is spendable
   currency and may decrease. Score is never reduced by scrap spending.
5. Collapse = zero salvage. No partial recovery.
6. At most one evolution (breakthrough) per artifact.
7. Estimated values are ranges (`estimated_value_min/max`); the exact
   `decayed_value` is server-only, never rendered.
8. Decay never destroys artifacts; fading items remain sellable.
9. Season-end: unsold shed items liquidate at 25% of decayed value
   (clearance sale) before characters are deleted; SeasonRecords are
   written and verified first. Characters are deleted only after.
10. Faction standing/influence must never alter push/collapse physics.
11. PvP pressures ride the existing market vocabulary (saturation,
    irritation, budget) as one-way downward clamps; no new multiplier
    terms; purge lazily on read — no maintenance hook.
12. Transcript is fire-and-forget JSONL via the inherited `_log_event`
    wrapper; activities never own the file handle or lifecycle. Bot events
    go to a separate `transcript_bots.jsonl`.
13. Factions are data (`content/factions.yml`), not class hierarchies.
14. Display names unique; sessions enforced server-side; progressive
    onboarding bitmasks affect UI visibility only, never server gating.

## 8. Directory layout

```
magic_mountain/
├── AGENTS.md, ARCHITECTURE.md, DECISIONS.md   # agent + architecture docs
├── Makefile, cpanfile, magic_mountain.yml
├── bin/                # walkthrough, checks, analysis scripts
├── lib/MagicMountain/
│   ├── Activity/{Prospecting,MarketVisit,Pawn}.pm
│   ├── Bot/            # policies + Routine + Agent
│   ├── Command/        # CLI (bot_turn, advance_day, simulate, admin...)
│   ├── Controller/     # thin HTTP adapters
│   ├── Model/          # JSON persistence (one class per file)
│   ├── Service/        # extracted logic
│   └── Activity.pm, Controller.pm, Model.pm, Maintenance.pm, Crier.pm
├── templates/          # .ep templates
├── public/js/          # all client JS (zero inline)
├── content/            # YAML: artifacts, factions, skills, bots, events, flavor
├── t/                  # test suite (82 files)
├── data/               # runtime JSON persistence
└── script/mountain     # entry point
```