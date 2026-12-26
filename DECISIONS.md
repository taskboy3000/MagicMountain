# ProspectBoy 3000 — Decisions

Design decisions, rejected alternatives, future states, and open questions.
Companion to `ARCHITECTURE.md` (durable structure).

**Rules for this file:**
- Entries are written once and dated. Do not edit an entry to track code
  changes — when a future state is implemented, move its description into
  `ARCHITECTURE.md` or the code itself and mark the entry **Implemented**.
- Superseded or abandoned entries are marked **Superseded**/**Abandoned**
  with a pointer; never deleted (git history is the deeper archive).
- "Proposed" means a design option that may never be built. It is not a
  commitment and not a description of current behavior.

---

## Decision records

### D1 — Bots run as an external subprocess, not in-process (Implemented)

**Context:** the maintenance window needed to run bots daily. The first
design ran bots in-process via `$ua->server->app` inside the timer callback.
**Problem:** a single-process daemon cannot serve blocking HTTP requests
made from inside its own event-loop callback — the loop blocks and the
bots' requests hang.
**Decision:** spawn `bot-turn` as an external subprocess
(`Mojo::IOLoop->subprocess`). Benefits: event loop stays responsive; the
command is manually runnable for debugging; one bot-execution path for
production and manual runs; `MM_SKIP_CATCHUP=1` prevents double-rolling
the day. See `ARCHITECTURE.md` §2.

### D2 — No central Engine coordinator (Rejected)

**Context:** a candidate design added an Engine object coordinating game
flow on top of Mojolicious.
**Decision:** rejected. Mojolicious is already the application lifecycle
root (event loop, dispatch, timers, lifecycle hooks); an Engine would be an
artificial second coordinator. The real rule — *gameplay behavior must not
leak into controllers, raw state hashes, timers, or persistence plumbing* —
is satisfied by focused classes (Activity, Service::*, Model::Character).

### D3 — Activities are persisted entities, not transient services (Implemented)

Activity state (phase, artifact, customer) is persisted in `activities.json`
and linked from `character.pending_activity_id`. This makes in-flight game
sessions survive requests and day rollover, and lets bots replay the exact
same dispatch path. The alternative (in-memory activity objects) was rejected:
state would be lost on restart and duplicated across request handling.

### D4 — Illegal transitions die loudly (Implemented)

A dispatch whose action is not in the current phase's transition table is a
hard `die`, not a graceful 400. Rationale: the game should never generate an
illegal request; if one appears, the bug is in the caller, and failing at the
boundary is what surfaces it. Bots cannot bypass phases because the table is
consulted on every dispatch.

### D5 — The pre-Engine `BotRunner` service is retired (Superseded by D1)

`Service::BotRunner` was removed when bot execution moved to
`Command::bot_turn`. Any reference to it is historical.

### D6 — Lazy daily rollover was replaced by in-process maintenance (Superseded)

The original design refreshed AP lazily on request (`last_refreshed_day`,
`turns_remaining`). Replaced by the timer-driven maintenance window;
`turns_remaining` remains as a vestigial column, never read or updated
during gameplay.

### D7 — Selling is a separate activity from prospecting (Implemented)

Prospecting and selling have different AP costs and different lifecycles;
artifacts enter the Shed after prospecting and are sold later, possibly on
another day. An earlier design sold inside the prospecting activity; its
`offers` column was removed. Customer-first selling (a buyer appears with
hidden demand) replaced player-initiated listing.

---

## Future states (proposed, not implemented)

### F1 — Black Market encounter (Proposed)

Instead of the current separate Pawn activity: when a faction is dominant
(climate intensity ≥ leading, margin > 4), its `banned_traits` block normal
Bazaar offers, and on the first Bazaar visit of the day a broker intercepts
with a modal offer inside the Bazaar panel (not a separate nav item).
Premium `1.2 + (decayed_value/100) × 0.4` (cap 2.5×); seizure
`0.05 + (decayed_value/200) × 0.30` (cap 0.35), both shown to the player.
SMUGGLING level reduces seizure 5pp/level, level 4 rerolls the first
seizure once daily. Seized artifacts log to `Model::BrokersCache` for a
possible `brokers_cache_resurface` event (also proposed). Would need
`Activity::BlackMarket`, `Controller::BlackMarket`, routes
`/black_market/{accept,withdraw}`, `Service::MarketGate`,
`Bot::BlackMarketPolicy` — none exist today. The current game uses **Pawn**
(`/pawn`, `/pawn/offer`, `/pawn/dismiss`, `/pawn/offer_next`).

### F2 — Commission system (Proposed)

After the second sale to a faction, the faction may issue one active
commission (target behaviors, attempt count, premium multiplier). Fulfilled
by selling a matching artifact; expires as prospecting attempts are made.
`content/flavor/commission_triggers.yml` exists; no workflow does.

### F3 — Desperate Recruiter (Proposed)

When a faction trails significantly in influence, faction-specific events
offer premium standing or bonus scrap. Gated behind
`faction_sales[faction_id] >= 1`. General catch-up events exist today.

### F4 — Faction arrival lines (Proposed)

`Market#begin` currently returns `disposition` (server-only classification,
not displayed). Future: an in-character arrival line from
`negotiation_reactions.yml` `arrival:` category (not yet implemented),
superseding the disposition label in the presentation contract.

### F5 — Web control for early season end (Proposed)

`POST /season/end` — route commented out. Today: maintenance auto-finalizes
past season length; `end-season` CLI finalizes early.

---

## Open design questions

### Q1 — Black Market interception conditions (open)

If F1 is built: should an eligible broker intercept a Bazaar visit, and
under what condition (first visit of day? shed contains banned item?
climate intensity)?

### Q2 — Trait saturation fallback mismatch (open)

Config default is `0.01`; `Service::Market::dynamic_multiplier` falls back
to `0.02` only if the config key is absent. Should the defensive fallback
also be `0.01`?

### Q3 — Irritation on counter-offer rejection (open)

Counter-offer rejection currently adds no irritation (rejection implicitly
happens by offering a different item; the pending counter is cleared and a
fresh counter generated). This was adjusted during implementation. Adding
irritation-on-reject is a candidate future balance lever.

### Q4 — Season-end clearance vs. forfeit edge cases (open)

Clearance sale liquidates unsold items at 25% before character deletion.
Whether archived dispositions should ever be re-readable for player-facing
history beyond the recap is unresolved (SeasonRecords survive deletion by
design; no reader beyond `Service::SeasonRecap` exists today).

---

## Historical pointers

- `docs/architecture-drift-report.md` (2026-08-13, status 2026-09-07):
  24 boundary-drift items found against the pre-split docs; 4 fixed,
  several accepted by design, the rest open. Written against
  `GAME_ARCHITECTURE.md` §4 as it existed then — read section references
  against git history of that file.
- `docs/review/` (2026-10/11 review pass): baseline, architecture map,
  gameplay facts, bug findings, action items (P5.2 "doc diet" is what
  produced this split).
- The full pre-split text of `GAME_ARCHITECTURE.md` (2,501 lines) remains
  in git history: `git log --follow -- GAME_ARCHITECTURE.md`.