# Proposal: Push Tension, Reachable Negotiation, Choice Events (D1+D2+D3)

**Status: APPROVED 2026-12-09 — all five open questions answered.**
Decisions: D1 approved with **both levers** (base risk + diminishing gains,
sim-picked values); D2-b **sim-decided** between multiplier raise and side
benefit; D2-c **band-then-number** (selling L2 → band, L3+ → exact); D3
**roster kept** (all four events). Implementation proceeds per the
sequencing section: D3 → D2 → D1.

Scope decision (2026-12-09): the three gameplay directions are bundled as one
proposal. D4 (AP-per-push economy) is explicitly excluded — most invasive,
needs its own proposal if ever pursued.

Evidence base: `docs/review/04a-gameplay-facts.md` (sim-verified numbers) and
`docs/review/04b-gameplay-synthesis.md` (verdict). Queue items: P3.1–P3.3 in
`docs/review/ACTION_ITEMS.md`.

---

## Current state

The game has three decision layers — push, sell, negotiate — but simulations
show exactly one is a live decision, and it has a one-sentence dominant
answer. (04b, verdict section.)

### Push loop (D1 target)

- Collapse chance is **exactly 0** inside the stable band: the check is gated
  on `ratio > stable_threshold` (`Activity/Prospecting.pm:458`, thresholds
  default `{ stable => 0.30, strained => 0.65 }`).
- Past the band: `(stressed³) × 0.80` — ≤1% until ratio ≈0.6, ≤14% until
  ≈0.71. "One more push" stays +EV deep into the danger zone.
- Gain per push is a flat random draw (`base_gain_min..base_gain_max` from
  `content/prospecting.yml`, e.g. 3–5 / 4–8; `Prospecting.pm:483-484`). No
  diminishing returns with push count.
- Dominant policy is one sentence — **"push until the stage leaves stable,
  then stop."** The `stage_guard` bot implements exactly this and wins: 3×
  first, 0× last, avg score 495 vs 254 for the worst profile.
- Score spread is dominated by policy choice (~240 pts between profiles vs
  ~84 typical top-2 gap). The meta-game dwarfs the in-game game.

### Market (D2 target)

- 89% of market visits (675/757) end in send-away. Counter-offers: 543
  issued, 90 accepted (17%). stand_pat: used **once** in six 30-day seasons.
- `market_faction_loyalty = 0` (default config, `MagicMountain.pm:82`)
  removes faction targeting, so customers arrive mostly un-matchable.
- Matches auto-sell at 1.2× (selling skill 1–2) / 1.4× (skill 3+)
  (`Service::Market::match_pricing`); the best non-match outcome is ~0.95×.
  **Perfect haggling loses to no haggling.** No rational player engages the
  negotiation branch.
- The customer's absolute budget is hidden behind pressure-state labels —
  the precision/maxed corner is undiscoverable even by players who want it.

### Events (D3 target)

- 14 events exist (`content/events/*.yml`), all passive `trigger: begin`,
  all auto-resolved.
- The choice machinery is **built and tested**: `Service::RandomEvents::draw`
  populates `choices` without applying effects (:342-365), condition-filtered
  choices (:422-426), `apply_choice` (:393), the `/prospecting/resolve_event`
  route, and bot resolution via `choice[0]` (`Bot/Routine.pm:72-75`).
  Zero content uses it. The decision surface is nil.

### What the review already built for us (enablers)

- **P2.3** — `Service::Market` is now the single settlement brain (pure
  computation, zero persistence). Rebalancing the economy is finally safe;
  this proposal's prerequisite is met.
- **P1.4** — the `faction_loyalist` bot policy's `faction` → `faction_id`
  key bug is fixed; wiring it to a profile was deferred to D2 by design.
- **P2.4** — `Service::Market::budget_reveal` view rule exists; budget
  disclosure as a skill reward has a natural owner.
- **P2.1** — AP costs live in one transitions table
  (`Activity::action_for`/`ap_cost_for`). If any lever later wants an AP
  price, it is a table edit, not a refactor.

### What should NOT change (04b: evidence says it works)

- Collapse = total loss (keeps the ceiling real; 24.9% collapse rate shows
  risk is felt when ignored).
- Shed decay floor at day 10 (bounds hoarding without killing it).
- Bots sharing the human HTTP path.
- Season length and score-based ranking.

---

## Design constraints

1. **Every lever ships behind a config key or content value with a sim
   before/after gate.** Nothing changes for players until `bin/run_sims`
   proves the success criterion. The sim harness already supports named
   configs (`bin/run_sims --config`), config override via `MM_CFG_FILE`, and
   direct `$app->config` mutation in `Command/simulate` (the
   `market_counter_offers` precedent) — variant runs need no new machinery.
2. **No new frameworks, no new persistence shapes.** All three directions
   ride existing config keys, content YAML, and service boundaries.
3. **D1 deliberately crosses a line an earlier proposal drew.**
   `docs/proposal_factional_dominance.md` constrained itself to "no touch to
   push/collapse physics (per §17 #13)". That constraint was scoped to the
   dominance work; the review evidence makes push tension the highest-leverage
   gameplay item. **This proposal asks for explicit approval to touch the
   push curve.** (Starting-instability effects remain off-limits except via
   the existing upcycling effect table.)
4. **Determinism preserved:** `MM_RAND_SEED` seeding and the RNG-order
   contracts (budget before portrait, `Service::Market`) are untouched.
5. **Docs duty:** `docs/TUNING.md` updated for every new/changed default
   (AGENTS.md); `GAME_ARCHITECTURE.md` §4 rows updated if a boundary moves;
   `bin/walkthrough` updated for any endpoint change.

---

## D1 — Push-loop tension

**Problem.** The stable band is a free lunch and the danger zone is
under-priced. Tension requires the *next* push to be genuinely close to
break-even for a meaningful stretch of the curve.

**Options (each independently simmable; recommend a+b):**

- **D1-a — Base risk inside the stable band.** New config key
  `push_risk_base` (default **0** = today's behavior): every push collapses
  with probability `push_risk_base`, independent of stage. The cubic past the
  stable band is unchanged. Candidates to sim: 0.02, 0.04, 0.06. At 4%, a
  6-push stable run carries ~22% cumulative risk — the last stable push stops
  being free, but the band still rewards confident play.
- **D1-b — Diminishing gains.** Gain per push scales down with
  `push_count` (e.g. `int($gain * 0.8 ** $push_count)` with a floor of 1, or
  a linear ramp). Converts long stable runs from "free value printer" into
  "good but degrading returns" without touching collapse physics at all.
  Content-visible via the existing `base_gain_min/max` + a new config knob
  for the falloff.
- **D1-c — Push value discount.** Collapse risk already destroys value; a
  per-push sale discount would double-punish pushing. **Not recommended** —
  listed only to record that it was considered and rejected.

**Why a+b together:** (a) makes the *last* push in the safe zone a real
gamble; (b) makes *every* push slightly less attractive the more you've
taken. Either alone leaves a one-sentence policy alive; together they make
"how far do I push" a per-artifact, per-day decision.

**Success criterion (P3.1):** no single push policy dominates across the
6-profile sim mix; close-call rate (top-1/top-2 gap <50) rises from ~33% of
runs. Measured with `bin/run_sims` at ≥3 seeds × 2 configs per candidate.

**Risk.** Over-tuning kills the game's identity: collapse = total loss works
*because* risk is optional. If sims show collapse rates climbing past ~35%
or scores collapsing uniformly, back the lever out (defaults are 0/no-op
until flipped).

---

## D2 — Make negotiation reachable

**Problem.** The negotiation layer is dead content because (i) customers
arrive un-matchable, (ii) haggling perfectly still loses to not haggling,
(iii) the information the precision corner needs is hidden.

**Levers (each independently testable; recommend all three):**

- **D2-a — Turn on faction loyalty.** Flip `market_faction_loyalty` to 1
  (config exists; `Service::Market::weighted_faction` implements the
  standing/snub weighting: `1.0 + standing×0.25 − snubs×0.25`, floor 0.2).
  Standing becomes a targeting strategy: sell to the faction that wants you,
  get more matchable customers. Wire the fixed `faction_loyalist` bot policy
  (P1.4) to a profile in `content/bots.yml` so sims actually exercise it —
  this was the deferred half of P1.4.
- **D2-b — Close the match/non-match gap.** Matches auto-sell at 1.2–1.4×;
  non-match ceiling ~0.95×. Candidate levers, in order of preference:
  1. Raise the non-match settlement multiplier (Service::Market's
     "settles sometimes, at half value" path) toward ~1.05–1.1×, so a
     haggled non-match is competitive with an unhaggled match.
  2. Give non-match sales a side benefit the match path lacks (small
     standing growth with the snubbed/rival faction, or scrap bonus) so
     send-away is never the default rational act.
  Sim first; pick whichever single change moves counter-acceptance without
  trivializing matches.
- **D2-c — Budget as a skill reward.** Selling skill reveals customer budget
  information as it levels (e.g. L2: exact band label; L3+: exact number,
  routed through the existing `Service::Market::budget_reveal` view rule).
  The precision/maxed corner becomes discoverable *because* a player invested
  in selling skill — the review noted skills are side grades
  (86 purchases/180 bot-seasons); this gives skill investment a payoff that
  only matters where skill is already spent.

**Success criterion (P3.2):** counter-offer acceptance and stand_pat usage
rise from near-zero; send-away rate drops below ~50% (from 89%).

**Risk.** Loyalty-on changes customer distribution globally; the
`bin/check_loyalist_balance` tool's output is untrusted until its zeros are
root-caused (04b bug #1 caveat) — do not use it as the balance gate; use
`run_sims` transcripts + `bin/analyze`.

---

## D3 — Ship choice events

> **DECISION 2026-12-09 (implementation-time):** D3 proceeds by **realigning
> the event system with `docs/Events_v2.md` §2**: the artifact is drawn
> first and events fire *alongside* it (mutating the drawn artifact in
> place), replacing the current "event replaces the artifact draw" wiring —
> which contradicted the spec and left three shipped events
> (`seismic_echo`, `unstable_pocket`, `secondary_signal`) with silently
> discarded artifact effects. The fork-in-the-vein event below is the
> spec's original `seismic_echo` design. User approved this realignment
> over the content-only fallback.

**Problem.** Zero choice content despite built machinery. Cheapest
high-value gameplay item: decision surface at near-zero code risk.

**Proposal.** 3–4 choice events, one per event file, mixed triggers so they
appear in prospecting, market visits, and global draws:

1. **Prospecting** — *The fork in the vein*: the artifact resonates two ways;
   push for higher value now (instability +X) or bank a smaller certain
   gain. Risk/reward with partial information (show estimated value range,
   not the roll).
2. **Market visit** — *The appraiser's tip*: a rival offers to sell you a
   customer's budget read before negotiation (scrap cost → reveals exact
   budget for this customer). Ties D3 into D2-c's information economy.
3. **Global** — *The mountain's mood*: accept a blessing (small scrap, small
   instability nudge) or refuse (keep pride, no effect but a transcript
   beat). Low-stakes tutorial-shaped event to exercise the flow.
4. *(Optional)* A cross-faction event that only fires under
   `market_faction_loyalty` — validates D2-a in the wild.

**Schema** (extends existing YAML; `draw` already honors `choices`,
condition-filters them, and discards the event if none survive):

```yaml
- id: fork_in_the_vein
  weight: 5
  trigger: begin
  min_day: 3
  text: "..."
  choices:
    - id: press_on
      text: "Force the resonance. (+value now, +instability)"
      effects:
        - value_delta: 4
        - instability_delta: 2
      result: "You force it. The artifact screams; the value climbs."
    - id: bank_it
      text: "Stop. Take what you have."
      effects:
        - scrap_delta: [3, 8]
      result: "You back off and pocket the loose parts."
```

**Code work:** effectively zero. The route (`/prospecting/resolve_event`),
activity handler (`Activity/Prospecting.pm:359+`), template fragment
(`templates/prospecting/event_choice.html.ep`, landed in P2.4), bot path
(`Bot/Routine.pm` resolves `choice[0]`), and `apply_choice` persistence
contract (callers save — header comment in `Service/RandomEvents.pm`) all
exist and are tested. Work is content + tests.

**Bots:** `choice[0]` is fine for sims (it exists to prove the path, not to
play well). A future bot policy could prefer choices by state; explicitly
out of scope here.

**Success criterion (P3.3):** choice events appear in sims at their drawn
rate, resolve without errors across all seeds, and transcripts show real
player choices in live play (qualitative — first season after ship).

**Risk.** Near-zero. Only real risk: an event whose choices are dominated
(dead content again). Mitigation: each event's two choices must have
different risk profiles, and a sim pass checks both get taken.

---

## Sequencing & test plan

Order within the bundle (independent, but this order builds evidence first):

1. **D3** — content-only, no config risk; revives tested-but-dead machinery;
   ships first to validate the event pipeline end-to-end.
2. **D2** — config + service-value changes; all inside `Service::Market`
   (P2.3's extraction makes this a small, testable diff).
3. **D1** — curve changes last, because they need the most sim rounds and
   the strongest approval (constraint #3 above).

For each step:

- **Before:** `make ci-check` green; record sim baseline
  (`bin/run_sims --seeds 1-5`, current configs).
- **During:** unit tests for every changed service function (AGENTS.md:
  service classes must have tests); `MM_CFG_FILE` variant runs for each
  candidate value.
- **After:** sim gate against the success criterion above; `make ci-check`;
  `make cover && make report` (85%+); `docs/TUNING.md` updated;
  `bin/walkthrough` updated if any endpoint changed (none expected);
  ACTION_ITEMS.md marked done.

Rollout: every behavioral default ships **off/unchanged** (config default =
current behavior) until a sim-verified candidate is flipped in a follow-up
commit. Players never see an unvalidated balance change.

---

## Open questions — RESOLVED 2026-12-09

1. **D1 approval:** APPROVED — both levers, config-gated, sim-picked.
2. **D1 lever preference:** both (a + b).
3. **D2-b direction:** sim-decided between raising the non-match multiplier
   and a non-match side benefit.
4. **D2-c disclosure shape:** band-then-number (L2 → band label, L3+ →
   exact number).
5. **D3 event roster:** kept as sketched (all four events).

Implementation proceeds step-by-step per the sequencing section, with
`make ci-check` before every commit and nothing pushed until the user pushes.