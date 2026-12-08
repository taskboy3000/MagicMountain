# 04a — Gameplay Facts: Decision Space and Economy (2026-12-07)

Facts only, no design opinions. Every number below was verified against source
(code line references given) or measured in simulations run 2026-12-07.
Live `./data/` was never touched: sims ran via `Command::simulate` in
`tempdir(CLEANUP => 1)` (lib/MagicMountain/Command/simulate.pm:55).

Complaint under investigation: *"the decisions aren't interesting —
push-your-luck choices lack tension; optimal strategy is too clear or too
shallow."* This document supplies the raw material for judging that.

---

## A. Turn loop

### Day structure
- Season length default **30 days** (`default_season_length`).
- Each day every character's action points reset to
  `action_points_max` (DailyMaintenance.pm:30–32). **Unused AP are lost.**
- Default AP is **20** (`default_action_points`, MagicMountain.pm:68).
  Note: `Command::simulate` creates bot chars with **15** AP
  (simulate.pm:138–139), so sim numbers below are at 15 AP/day, not 20.

### AP costs (verified from transition tables + handler code)

| Action | AP cost | Source |
|---|---|---|
| Prospecting `begin` | **2** (adjustable by daily mod `prospect_ap_cost`) | Prospecting.pm:11, 205–207 |
| Prospecting `push` | **0** | Prospecting.pm:12 |
| Prospecting `stop` | **0** | Prospecting.pm:13 |
| Prospecting `resolve_event` | **0** | Prospecting.pm:14 |
| Market `begin` | **1** | MarketVisit.pm:10 |
| Market `offer` / `send_away` / `accept_counter` / `stand_pat` | **0** | MarketVisit.pm:11–14 |
| Pawn `offer` | **1** | Pawn.pm:8 |
| Pawn `dismiss` / `offer_next` | **0** | Pawn.pm:9–11 |
| Skill purchase | **0** (costs scrap only) | SkillTraining.pm |

Handlers charge AP themselves; dispatch does not.

**Key structural fact: pushing is free.** The only costs of the
push-your-luck loop are (a) collapse risk and (b) shed decay on unsold items.
AP constrains *activity starts*, never pushes.

### Activity lifecycle
- One pending activity per character at a time (`pending_activity_id`).
- Prospecting: `idle → begin → processing → {push, stop, resolve_event}`.
  `stop` puts the artifact in the shed at full value; `collapse` destroys it
  (reward 0); `breakthrough` puts the evolved item straight in the shed and
  ends the activity (Prospecting.pm:616–695).
- Market: `idle → begin (costs 1 AP, generates a customer) → negotiating →
  {offer, accept_counter, stand_pat, send_away}`. A sale, a maxed sale, or a
  stormed-off customer ends the visit; `send_away` always ends it.
- Pawn: `idle → offer (1 AP) → result → {dismiss, offer_next}`. Only items
  with a banned trait (set by the dominant faction's climate) are pawnable;
  the pawnshop pays a premium with a seizure gamble (Section B.5).

### Random events
- 14 events exist in `content/events/`: 4 global, 4 market_visit, 6
  prospecting. **Zero choice events** — every event is passive/auto-resolved.
  The choice-event code paths (Prospecting.pm:225–259, `resolve_event`
  handler, bot's `choice[0]` auto-resolve) are dead code in current content.
- Draw chances: prospecting `begin` 0.20, market_visit `begin` 0.15
  (RandomEvents.pm).
- A prospecting event **costs the full 2 AP** and replaces the artifact draw
  (Prospecting.pm:222). A market event costs **0 AP** and replaces the visit
  (MarketVisit.pm:231–232).

### Season end
`SeasonFinalizer::finalize` (SeasonFinalizer.pm): ranks characters by
`score`, ranks factions by influence, and clears the shed — **unsold items
count for 25% of their last-known decayed value** toward the final score.
Final scores are written to `season_records`; they are *not* in transcripts
(hence the reconstruction method in Section D).

---

## B. Economy with numbers

### B.1 Artifacts (`content/prospecting.yml`, 10 specs)

| id | weight | base_value | max_inst | growth | gain | evo thresh/chance | bt mult |
|---|---|---|---|---|---|---|---|
| thermal_box_001 | 10 | 5 | 14 | 1–2 | 3–5 | 0.25 / 0.12 | 1.5–2.0 |
| void_core_001 | 8 | 6 | 16 | 1–2 | 3–6 | 0.20 / 0.12 | 1.5–2.5 |
| crystal_chime_001 | 5 | 8 | 10 | 1–3 | 4–8 | 0.40 / 0.21 | 2.0–3.0 |
| aqueous_receiver_001 | 7 | 5 | 12 | 1–2 | 3–5 | 0.30 / 0.12 | 1.5–2.0 |
| cold_storage_001 | 6 | 6 | 14 | 1–2 | 3–6 | 0.30 / 0.15 | 1.5–2.5 |
| revelation_lens_001 | 5 | 8 | 12 | 1–2 | 4–7 | 0.35 / 0.18 | 2.0–3.0 |
| force_resonator_001 | 7 | 5 | 16 | 1–3 | 3–5 | 0.25 / 0.12 | 1.5–2.0 |
| memory_fabric_001 | 4 | 10 | 12 | 1–2 | 4–7 | 0.35 / 0.15 | 2.0–2.5 |
| biotelemeter_001 | 6 | 6 | 12 | 1–2 | 3–6 | 0.30 / 0.12 | 1.5–2.0 |
| sanitation_coil_001 | 5 | 5 | 14 | 1–2 | 3–5 | 0.30 / 0.12 | 1.5–2.0 |

Value-label tiers (`artifact_value_labels.yml`): negligible ≤5, low ≤10,
middling ≤20, ordinary ≤35, uncommon ≤55, rare ≤80, high >80.

### B.2 Initial artifact state (Prospecting.pm:113–150)
- `instability = starting_instability (0 for all 10 specs) + rand(8)`
  plus the dominant faction's `starting_instability_mod` (climate).
- `value = base_value + 2 (if prospecting skill ≥2) + 2 (if ≥3)`.
- Prospecting ≥4 adds +1/+1 to the gain range.
- Prospecting ≥3 doubles draw weight for specs with `base_value ≥ 8`
  (only crystal_chime and revelation_lens qualify).

### B.3 Push mechanics (Prospecting.pm:425–501) — the core loop
On each push, in order:

1. **Instability growth:** `rand(growth_min..growth_max) − upcycling
   growth_reduction + daily mod`, floored at 1.
2. **Stage update:** ratio = instability / max_instability;
   stable ≤ `stable` threshold (0.30–0.35), strained ≤ `strained` (0.60–0.70),
   else unstable.
3. **Collapse check** (before evolution):
   ```
   if ratio > stable_threshold:
       collapse_chance = ((ratio − stable) / (1 − stable))³ × 0.80
   cap at 1.0; multiply by daily mod collapse_chance_mult
   ```
   Collapse = **total loss**, reward 0, activity ends.
4. **Evolution check:** if `can_evolve && !has_evolved && ratio ≥
   evolution_threshold`, roll `evolution_chance` (+ upcycling bonus).
   Success → **breakthrough**: `value × rand(bt_min..bt_max)`, instability
   spike +2/+3, item goes to shed immediately, activity ends.
5. **Value gain:** `value += rand(base_gain_min..base_gain_max) +
   upcycling value_gain_bonus`.

Worked example (thermal_box, stable threshold 0.35, max 14):
- Push 1: instability 0–7 (rand(8)); if it lands ≤4 (ratio ≤0.35) still
  "stable" and collapse chance 0.
- At instability 7 (ratio 0.50): stressed = (0.50−0.35)/0.65 = 0.23;
  collapse = 0.23³ × 0.80 ≈ **1.0%**.
- At instability 10 (ratio 0.71): stressed = 0.56; collapse ≈ **14%**.
- At instability 12 (ratio 0.86): stressed = 0.78; collapse ≈ **38%**.
- At instability 13 (ratio 0.93): stressed = 0.89; collapse ≈ **57%**.

The cubic means collapse risk is negligible while stable and ramps hard near
the top — but the *expected value* of a push is positive almost everywhere
because gains (3–8) are small relative to typical collapse costs only at the
very top of the curve.

### B.4 Shed decay (ShedItem.pm:40–64; all specs use defaults)
- Days 0–1 (`fresh`): multiplier 1.0.
- Days 2–4 (`settling`): linear 1.0 → 0.75.
- Day 5+ (`fading`): slope −0.0833/day (0.25 over 3 days), floor **0.40**
  (reached day 10).
- `apply_daily_decay` overwrites the player-facing value estimate to ±20% of
  the decayed value — **holding an item past day ~2 guarantees you never see
  its true value again**, and every day of holding costs 8.3% of value.

### B.5 Pawn (PawnCalculator.pm, Pawn.pm)
- Only items whose behaviors include a faction-climate **banned trait**.
- Offer = `decayed_value × premium`, premium uniform over {2.0, 2.5, 3.0, 3.5}.
- Seizure chance = `0.05 + (decayed/200) × 0.30`, cap 0.35;
  smuggling skill −0.05/level, floor 0.02; smuggling L4 rerolls the first
  seizure of the day.
- Seizure = total loss of the item.

### B.6 Market formulas (MarketVisit.pm)

**Customer generation (begin, lines 278–317):**
- Faction drawn by weight: `1 + standing×0.25 − snubs×0.25`, floor 0.2,
  standing capped at 10 (lines 40–59).
- `base_budget = 30 + rand(30)` → 30–59.
- `soft_budget = base_budget + standing×5 + climate budget_delta`.
- `absolute_budget = int(soft_budget × 1.2)`.
- `irritation = rand(4)` (0–3), threshold 4.
- `settle_chance` = faction value, default 0.15.
- `loyalty_free_mismatches = 1` after first sale to that faction.
- With `market_faction_loyalty = 0` (default, MagicMountain.pm:81) there is
  **no faction targeting possible** — customers are drawn by standing/snub
  weights only.

**Offer resolution (lines 386–512):**
- **Match** (item behavior ∩ customer desired behaviors, nonempty):
  offer = `int(decayed × dyn_mult × match_mult)`, match_mult = **1.2**
  (**1.4** with selling ≥3), times climate trait biases. Auto-sells.
- **No match:** offer = `int(decayed × dyn_mult × 0.5)`; with
  `settle_chance` (0.15) it's accepted as a settle sale, otherwise it becomes
  a **counter-offer** (if `market_counter_offers = 1`, the default).
- **Counter-offer:** `counter_pct = 0.75` (0.80 if ≥2 sales) + standing×0.01,
  cap 0.95, floor 0.5×; counter = `int(decayed × dyn_mult × counter_pct)`,
  capped at customer's remaining absolute budget. Player may accept,
  stand_pat, or ignore.
- **Banned trait** (dominant faction climate): offer refused outright
  (lines 422–444).

**stand_pat (lines 713–827):** price = `int(decayed × dyn_mult)` (full
multiplier, no discount). Success chance = `0.30 + selling×0.15 +
standing×0.02`, cap 0.85. Failure: irritation +1.5; at ≥ threshold (4) the
customer storms off and the visit ends.

**dyn_mult (lines 95–142):**
```
dyn_mult = faction base_multiplier
         × (1 − 0.02 × intake_per_trait, cap 0.50 discount)   # saturation
         × 0.50 if daily_intake ≥ appetite_base               # post-appetite
         × 1.30 if days_idle ≥ desperation_days               # desperation
```
Faction base multipliers (`content/factions.yml`): syndicate 1.1, libremount
0.9, others per file. `market_post_appetite_penalty` = 0.50,
`market_desperation_bonus` = 1.30 (MagicMountain.pm defaults).

**Scoring (lines 946–1125):** `score += value + bonus` (and scrap gets the
same). Standing deltas per sale:
- match: +2, or +1 if over soft budget;
- counter/stand_pat: +1; settle: 0;
- +1 if item evolved; +1 at ≥2 lifetime sales to faction; +1 at ≥4.

**Budget bonuses:**
- **Precision:** spent lands in [95%, 100%) of absolute budget → +15% of the
  sale value.
- **Maxed:** spent ≥ absolute budget → +20% bonus, sale ends the visit.
- **Over absolute:** no sale, irritation +2 (lines 949–953, 914–944).

**send_away (lines 831–895):** increments `faction_snubs[faction]`; refunds
+1 AP if nothing was sold that visit (`spent_so_far == 0`); gives **every
other faction +1 influence** (once per char per day via `snub_day`); ends the
visit. Snubs reduce that faction's draw weight by 0.25 each (B.6 above).

### B.7 Skills (`content/skills.yml`)
Costs per level: **100 / 250 / 500 / 1000** scrap. (Note: `docs/TUNING.md`
still lists 10/25/50 — stale; the YAML and SkillTraining.pm use the numbers
above.)

| Skill | Effects |
|---|---|
| prospecting (GEO-SENSE) | ≥2: +2 initial value; ≥3: +2 initial value, double draw weight for base_value ≥8; ≥4: +1/+1 gain range |
| upcycling (DEFRAG) | L1–4: growth reduction 1/2/3/4; value gain bonus 0/1/2/3; evo chance +0/+0/+0.02/+0.02; L4: initial instability −1 |
| selling (UP-CEL) | ≥1: value estimate ±15% (vs ±20%); ≥3: match mult 1.4 (vs 1.2); stand_pat chance +0.15/level |
| smuggling (SHADOW-ROUTE) | seizure −0.05/level (floor 0.02); L4 rerolls first daily seizure |

**Verified code quirk:** Prospecting.pm:119 subtracts the *full upcycling
skill level* (`$upcyc`) from initial instability whenever the level's effect
table has a nonzero `initial_instability_reduction` — i.e. any upcycling
level >1 reduces initial instability by the whole skill level, not by the
table's value (which is 0 except L4). Whether intentional or bug, the effect
is: upcycling L1–L3 artifacts start with instability reduced by 1/2/3
respectively.

### B.8 AP math (the whole economy in one line)
At 15 AP/day (sim) or 20 AP/day (default):
- A full prospecting run = 2 AP to begin; unlimited free pushes.
- A market visit = 1 AP to begin; free offers until the visit ends.
- So a day buys roughly **7 prospecting runs** (at 20 AP) or **15 market
  visits** — or any mix. AP never limits pushing.

---

## C. Dominant strategy analysis

### C.1 What the push loop actually offers
From B.3: while the artifact is in the stable band, collapse chance is
**exactly 0** (the check only runs when ratio > stable threshold). Each push
in the stable band is a **free +3 to +8 value with zero risk**. The decision
only becomes a gamble once ratio crosses the stable threshold, and even then
the cubic keeps collapse chance ≤ ~1% until ratio ≈ 0.6 and ≤ ~14% until
ratio ≈ 0.71.

Consequence: the "push-your-luck" decision is dominated by a simple policy —
**push until stage ≠ stable, then stop** — which is exactly what the
`stage_guard` bot does (`stop_at: unstable`, content/bots.yml:3). Any policy
that stops inside the stable band strictly forgoes free value; any policy
that pushes into unstable takes risk whose *early* portion is still ≈free.
There is no situation in which stopping early is +EV relative to pushing one
more time inside the stable band.

### C.2 What the market offers
- A **match** auto-sells at `decayed × dyn_mult × 1.2` (1.4 with selling ≥3).
  With typical dyn_mult ≈ 0.5–1.1 (base 0.9–1.1, minus saturation up to 50%,
  halved after appetite), a match sale realizes roughly **0.5–1.3× the
  item's decayed value** with no negotiation.
- A **non-match** starts at 0.5× and the counter ladder tops out at 0.95×
  (and is capped by remaining budget). So even perfect haggling on a
  non-match sells for **less** than an unmanaged match.
- Standing compounds: +standing×5 to soft budget, +standing×0.01 to counter
  pct, +0.25 faction draw weight per standing point, +1.05× loyalty bonus at
  ≥3 sales to a faction. But with `market_faction_loyalty = 0` there is no
  targeting, and the weighted faction draw already biases toward factions you
  have standing with.
- The precision/maxed bonuses (+15%/+20%) require tracking absolute budget
  (soft × 1.2) — the budget is **not shown to the player** directly, only the
  pressure state (COMFORTABLE/INTERESTED/WARY/STRAINED/OVER LIMIT, lines
  901–912). In 6 sims the maxed bonus fired **once** (sale_maxed = 1) and
  precision tracking was never observed in bot play.

### C.3 Observed bot behavior (evidence, not opinion)
- 757 market visits produced 675 send_aways (89%). With loyalty OFF, bots
  that can't find a match just snub and leave. Each snub gives +1 influence
  to every other faction — a measurable external cost.
- Counter-offers: 543 issued, 90 accepted (~17%). The haggle branch is
  mostly noise in bot play.
- stand_pat: used **once** in 6 sims (1 success, 1 fail logged). The
  mechanic is effectively unused.
- over_budget: 79 events; budget_exhausted: 0. The precision/maxed corner of
  the economy is essentially unexplored by current policies.
- Skills: 86 purchases, 11,000 scrap total (prospecting 21, selling 27,
  smuggling 11, upcycling 27 levels bought). Pawn: 86 offers, 81 sold, 5
  seized (5.8%), 4,280 scrap total (~53/sale).

### C.4 Score spreads (reconstructed final scores, Section D)
- Top-1 vs top-2 gap averaged **84.0** points (range 20–162);
  top-2 vs top-3 **106.7** (44–166); top-3 vs top-4 **47.3** (11–135).
- Profile means diverge widely: value_hoarder 254 vs stage_loyalist 495.
  The spread between the best and worst *policy* exceeds the spread between
  top finishers within a run.
- Close calls are rare: of 6 runs, the top-1/top-2 gap was under 30 points in
  1 run (20) and under 50 in 2.

---

## D. Simulation data

### Method
- Command: `perl -Ilib script/mountain simulate --count 6 --days 30 --seed N
  --counter-offers --multi-item --profile-weights "..." --output <path>`,
  seeds 1–6, 6 bots × 30 days, profiles: stage_guard_opportunist,
  greed_desperate, value_hoarder, fixed_highest, instability_loyalist,
  stage_loyalist. ~51 s per run. Transcripts + analysis harness in
  `/private/var/folders/mq/.../T/opencode/mm_sims_review/`
  (`analyze.pl`, `sample_events.pl`, `seed_1..6.jsonl`).
- **Final scores are not in transcripts.** Reconstruction: sale/pawn events
  (value + bonus) plus, at season end, 25% of last-known decayed value of
  unsold shed items (mirroring SeasonFinalizer's clearance rule). Estimates
  carry the ±20% estimate noise and the clearance approximation; treat as
  ±10–15%.

### Aggregate event counts (6 runs, server-side filtered)
| Event | Count | Note |
|---|---|---|
| artifact_start | 1,035 | |
| successful_pushes | 2,270 | 2.20 per start |
| stops | 310 | 30.0% of starts |
| collapses | 258 | 24.9% of starts |
| breakthroughs | 299 | 28.9% of starts |
| attempts per start | 2.73 | |
| market_visit | 757 | |
| offers | 1,322 | |
| sales (match/settle/counter/maxed) | 188 / 103 / 89 / 1 | |
| counter_offer issued | 543 | |
| accept_counter | 90 | ~17% of counters |
| send_away | 675 | all paired with influence_snub |
| over_budget | 79 | |
| refused (banned trait) | 39 | |
| stand_pat | 1 | used once |
| sale_maxed | 1 | |
| budget_exhausted | 0 | never fired |
| pawn offers / sold / seized | 86 / 81 / 5 | 5.8% seizure |
| skill purchases | 86 | 11,000 scrap |
| random_event | 420 | all passive |

### Reconstructed scores by profile (avg / min / max / sd, n)
| Profile | Avg | Min | Max | SD | n |
|---|---|---|---|---|---|
| value_hoarder | 254.3 | 73 | 380 | 111.3 | 7 |
| greed_desperate | 315.8 | 222 | 413 | 78.4 | 5 |
| stage_guard_opportunist | 403.5 | 263 | 705 | 203.0 | 4 |
| fixed_highest | 419.4 | 227 | 687 | 155.3 | 7 |
| instability_loyalist | 427.8 | 314 | 537 | 92.4 | 4 |
| stage_loyalist | 495.0 | 309 | 597 | 96.0 | 9 |

### Rank distribution (1 = best of 6)
- stage_loyalist: 3× 1st, 5× 2nd, 0× last (n=9) — dominant.
- instability_loyalist: 1× 1st.
- fixed_highest: 1× 1st, 3× last.
- stage_guard_opportunist: 1× 1st.
- greed_desperate: 0× 1st, 1× last.
- value_hoarder: 0× 1st, 4× last.

### Per-bot observations
- Highest single score: **705** (stage_guard_opportunist, 4 sales).
- Lowest: **73** (value_hoarder, 1 sale).
- value_hoarders recorded the most collapses (24–34 per bot) — pushing to a
  value target of 30 walks straight into the cubic risk zone.
- stage_loyalist bots recorded the most pushes (102–226) and the best scores.

### Known tooling caveats
- `bin/check_loyalist_balance` returned all zeros; root cause is a real bug
  in `SellPolicy.pm` (`$cust->{faction}` vs `faction_id` — the
  `faction_loyalist` accept_customer closure compares against a key that
  never exists, so it always returns false). Its output must not be relied
  on.
- Raw transcript push-family event counts double-count (bot re-log); the
  analyzer filters on `ap_category` for server-side events only.

---

## E. Open questions

Facts above raise these questions; answering them requires design judgment,
which is out of scope for this document.

1. **Is the stable band too safe?** Collapse chance is exactly 0 below the
   stable threshold, and ≤1% until ratio ≈0.6. Every push inside the stable
   band is free expected value. Should stable-band pushes carry *some* risk,
   or is the tension supposed to come from the decay clock instead?
2. **Does shed decay supply the missing tension?** Holding costs 8.3%/day
   after day 2 and the estimate degrades to ±20%. But decay only bites
   items you *don't* sell quickly; with 1 AP market visits and ~1.75 offers
   per visit, bots sell fast enough that decay rarely dominates. Is the
   hold-vs-sell decision reachable at all in practice?
3. **Is the market's match/non-match gap too wide?** Matches auto-sell at
   1.2–1.4×; the best possible non-match outcome is ~0.95× (and realistically
   0.5–0.8×). If faction targeting is off (`market_faction_loyalty = 0`),
   is the negotiation layer reachable, or is it decoration?
4. **The precision/maxed corner is unexplored** (1 maxed sale, 0
   budget_exhausted in 6 sims; budget is hidden behind pressure states). Is
   that a discovery problem (players don't see the budget) or a reward-size
   problem (+15%/+20% is small next to sale variance)?
5. **Are the skill costs reachable?** 100/250/500/1000 vs ~53 scrap/pawn
   sale and ~250–500 score/run. Bots bought 86 levels across 6×30 bot-days.
   Is the scrap→skill→score loop ever the decisive path, or is it a side
  grade?
6. **Counter-offer acceptance is 17%.** Is the haggle branch functioning as
   a decision at all, or do bots (and likely players) treat counters as
   noise?
7. **Score gaps are large and persistent** (top-1/top-2 avg 84, profile means
   diverge by ~240). Is variance between *policies* supposed to dwarf
   variance between *players*, or should the dominant-policy field be
   tighter?
8. **Choice events don't exist.** 14 passive events, zero choices. The
   event system's decision surface is currently nil. Was that the intent?

---

## Appendix: bugs and staleness noticed while verifying

These are facts encountered during verification, listed for the record:

1. **`SellPolicy.pm` `faction_loyalist` bug** — `%ACCEPT_CUSTOMER` compares
   `$cust->{faction}` (never set; customers carry `faction_id`) against
   `$p->{faction}`, so the loyalist sell policy never accepts anyone.
   `bin/check_loyalist_balance` output is therefore meaningless.
2. **`Prospecting.pm:119`** — initial-instability reduction subtracts the
   full upcycling *skill level* instead of the effect-table value (see B.7).
3. **`docs/TUNING.md`** lists skill costs 10/25/50; `content/skills.yml` and
   SkillTraining.pm use 100/250/500/1000.
4. **Choice-event code paths are dead** with current content (no event in
   `content/events/` defines `choices`).