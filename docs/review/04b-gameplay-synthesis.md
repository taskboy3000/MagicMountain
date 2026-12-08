# 04b — Gameplay Verdict: Why the Decisions Aren't Interesting (2026-12-07)

Facts: `docs/review/04a-gameplay-facts.md` (agent-extracted, sim-verified).
This document is the design judgment built on those facts.

## Verdict

**The complaint is confirmed, and the cause is structural, not a tuning
miss.** The game contains three decision layers (push, sell, negotiate), but
the evidence shows exactly one of them is a live decision, and that one has a
trivially dominant answer. Everything else is decoration the simulations
never touch.

## The three collapse points

### 1. The push loop has a free lunch until the last moment

- Collapse chance is **exactly 0** while the artifact is in the stable band
  (the check is gated on `ratio > stable_threshold`, Prospecting.pm:448).
- Every stable-band push is a guaranteed +3–8 value at zero risk.
- Past the band, the cubic keeps risk ≤1% until ratio ≈0.6 and ≤14% until
  ≈0.71 — "one more push" stays +EV deep into the danger zone.
- Therefore the dominant policy is one sentence: **"push until the stage
  leaves stable, then stop."** The `stage_guard` bot implements exactly this
  and wins (3× first, 0× last, avg score 495 vs 254 for the worst profile).
- A push-your-luck game where the optimal play is describable in one
  sentence, and where the risk curve is convex-down for 60% of its range,
  has no tension. Tension requires the *next* push to be genuinely close to
  break-even; here it is close to free until the very top.

### 2. The market negotiation layer is dead content

- 89% of market visits (675/757) end in send-away: bots that find no match
  just leave, snubbing factions (+1 influence to every rival).
- Counter-offers: 543 issued, 90 accepted (17%). stand_pat: used **once** in
  six 30-day seasons. Maxed-out sale: once. budget_exhausted: never.
- Root causes, all structural:
  - `market_faction_loyalty = 0` (default config) removes faction targeting,
    so customers arrive mostly un-matchable.
  - Matches auto-sell at 1.2–1.4× decayed value; the best possible non-match
    outcome is ~0.95×. **Perfect haggling loses to no haggling.** No rational
    player engages the negotiation branch.
  - The customer's absolute budget — the entire precision/maxed corner — is
    hidden behind pressure-state labels. Players cannot play that layer even
    if they wanted to.

### 3. Outcomes separate by policy choice, not by play

- Profile means range 254→495 (a ~240-point spread); the average top-1/top-2
  gap within a run is 84. **The meta-game (pick stage_guard-style play)
  dwarfs the in-game game.** When the correct policy is knowable from the
  rules alone and executing it is mechanical, matches are decided at
  character-creation time, not at the table.

## Secondary observations

- **Zero choice events.** 14 events exist, all passive/auto-resolved. The
  choice-event code paths (`resolve_event` handler, bot `choice[0]`
  resolution) are dead with current content. The event system's decision
  surface is nil.
- **The AP economy never constrains the interesting decision.** AP buys
  activity *starts* only; pushes, offers, and haggles are free. The one
  decision that should have tension (push) has no resource cost, and the
  decisions that cost AP (start a market visit) have no tension.
- **Pawn and skills are side grades.** ~53 scrap/pawn sale; skill levels cost
  100–1000 against ~250–500 score per season. 86 purchases across 180
  bot-seasons is marginal.
- **Decay is the only real clock, and it rarely bites.** −8.3%/day after day
  2 would supply tension, but bots sell fast enough (1 AP visits) that decay
  never dominates.

## Design directions (for the planning phase — not prescriptions)

These are options with tradeoffs, ordered by leverage. Each is testable with
the existing sim harness (`bin/run_sims`, ~51 s/run) before any content is
committed.

### D1. Put risk inside the stable band (push-loop tension)

The cubic curve must start climbing *before* the stable threshold, or gains
must diminish with push count, or pushes must cost something (AP or value
discount). Any of these converts "push until stage changes" from strictly
dominant into a real gamble. **Success criterion:** no single push policy
dominates across profiles; close-call rate (top-1/top-2 gap <50) rises from
~33% of runs.

### D2. Make the negotiation layer reachable (market tension)

Candidate levers, independently testable:
- Turn `market_faction_loyalty` on (the config exists; the code path is
  built) so standing → targeting becomes a strategy.
- Close the match/non-match gap (matches 1.2× vs non-match ceiling 0.95× is
  too wide) or give non-matches a reason to exist (better budgets,
  standing growth).
- Expose budget information as a *skill reward* (selling skill could reveal
  budget bands) so the precision corner becomes discoverable.
**Success criterion:** counter-offer acceptance and stand_pat usage rise from
near-zero; send_away rate drops below ~50%.

### D3. Ship choice events (decision surface)

The `resolve_event` machinery is built and tested; only content is missing.
Even 3–4 well-designed choice events (risk/reward trade with partial
information) would add a decision layer at near-zero code risk.

### D4. Make AP matter where it counts (optional, bigger rework)

Charging per-push or per-offer AP would tie the whole day's economy to the
tense decisions. This is the most invasive option and changes the game's
feel substantially — it belongs in a design proposal, not a tuning pass.

### What should NOT change (evidence says it works)

- Collapse = total loss (keeps the ceiling real; 24.9% collapse rate shows
  risk is felt when ignored).
- Shed decay floor at day 10 (bounds hoarding without killing it).
- Bots sharing the human HTTP path (clean architecture, verified).
- Season length and score-based ranking (no evidence of problems).

## Bugs found while verifying gameplay (feed chunk 05)

1. `Bot/SellPolicy.pm:6` — `faction_loyalist` compares `$cust->{faction}`,
   a key that never exists (customers carry `faction_id`,
   MarketVisit.pm:209; Customer.pm columns confirm). The closure is broken —
   **and currently dead content** (no profile in `content/bots.yml` selects
   it; loyalist profiles use `default`). Either fix the key and wire it to a
   profile, or delete the closure. `bin/check_loyalist_balance` output should
   be treated as untrusted until its own zeros are root-caused (the agent
   attributed them to this bug; the causal chain is not fully verified —
   the tool takes YAML inputs and may not exercise SellPolicy at all).
2. `Activity/Prospecting.pm:119` — initial-instability reduction subtracts
   the *full upcycling skill level* instead of the effect-table value (which
   is 0 except L4). Upcycling L1–L3 artifacts start with instability reduced
   by 1/2/3 — undocumented, probably unintended.
3. `docs/TUNING.md` lists skill costs 10/25/50; code uses 100/250/500/1000.
   The tuning doc is dangerously stale for exactly the doc a tuner would
   trust.
4. Choice-event code paths are dead with current content (see D3).