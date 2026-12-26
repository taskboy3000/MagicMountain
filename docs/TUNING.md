# Tuning Reference — Magic Mountain

Every tunable parameter in the game, where it lives, its current value, and
what it affects. Refer to this when adjusting game balance.

---

## 1. Application Config

**File**: `lib/MagicMountain.pm` → `defaultConfig` (hash). Override via
`magic_mountain.yml` at the repo root.

| Key | Default | What it controls |
|-----|---------|------------------|
| `secrets` | `[override-me]` | Session cookie signing key. **Set a real value in production.** |
| `end_of_day_hour` | `0` (midnight) | Hour (0–23) when daily maintenance fires. AP refresh, decay, Crier. |
| `maintenance_window_minutes` | `5` | **Reserved — not read at runtime.** Intended for a future maintenance route-guard; POD marks it "Planned". |
| `maintenance_bot_deadline_minutes` | `10` | Max minutes to wait for bots to finish before forcing rollover. `0` = immediate rollover; bots that haven't finished play on day N+1. The window is force-closed at the deadline regardless of the bot subprocess (deadline timer calls `_rollover` directly, with a 60s watchdog in `dailyMaintenance` as a safety net). |
| `session_timeout_minutes` | `30` | Minutes of inactivity before a session expires (also used by concurrent session cap). |
| `max_concurrent_sessions` | `10` | Max simultaneous active player sessions. `0` = unlimited. |
| `default_season_length` | `30` | Days in a season before end is recommended (not enforced — admin-triggered). |
| `default_season_label_prefix` | `Season` | Prefix for auto-generated season labels (e.g. "Season 1"). |
| `default_action_points` | `20` | Daily AP cap for all players. |
| `default_daily_turns` | `10` | Daily turn cap (legacy; AP is the primary resource). |

### Rate Limiting

| Key | Default | What it controls |
|-----|---------|------------------|
| `rate_limit_max_attempts` | `5` | Max failed logins per IP before block. |
| `rate_limit_max_attempts_per_name` | `5` | Max failed logins per username before block. |
| `rate_limit_window_minutes` | `15` | Sliding window for rate limit counting. |
| `rate_limit_block_minutes` | `15` | How long a blocked IP/username stays blocked. |
| `rate_limit_cleanup_interval` | `300` | Seconds between stale rate-limit entry cleanup. |
| `rate_limit_trusted_proxies` | `0` | Number of trusted reverse-proxy hops for IP detection. |

### Market Dynamics

| Key | Default | What it controls |
|-----|---------|------------------|
| `market_trait_saturation_rate` | `0.01` | Per-sale increase in trait saturation (1% each). |
| `market_max_saturation_discount` | `0.50` | Maximum price discount from trait saturation (50%). |
| `market_post_appetite_penalty` | `0.50` | Price penalty multiplier after faction appetite is exhausted. |
| `market_desperation_bonus` | `1.30` | Price bonus multiplier for artifacts that have sat unsold (idle). |
| `market_counter_offers` | `1` | Enable (`1`) / disable (`0`) counter-offers from buyers. |
| `market_multi_item` | `1` | Enable (`1`) / disable (`0`) multi-item sales per visit. |
| `market_faction_loyalty` | `0` | Enable (`1`) / disable (`0`) standing-weighted faction selection and loyalty access guarantee. When off, customer faction is uniformly random and no force-redirect occurs. Standing pricing/loyalty bonuses are not affected. |
| `faction_max_stars` | `5` | Maximum standing stars with any faction. |

### Bots / NPCs

| Key | Default | What it controls |
|-----|---------|------------------|
| `bots.count` | `0` | Number of AI NPC competitors to seed at season start. 0 = disabled. |
| `bots.profiles` | `[]` | Array of `{id: profile_id}` entries from `content/bots.yml`. Cycled through if count exceeds profile list. |
| `bots.action_points` | *(falls back to `default_action_points`)* | Daily AP for bot characters (defaults to same as human players). |

---

## 2. Artifact Specs (prospecting.yml)

**File**: `content/prospecting.yml`

Each artifact spec defines its own push math, decay, and signals. Fields
with defaults are applied by `_apply_defaults()` in
`lib/MagicMountain/Activity/Prospecting.pm`.

| Field | Default | Per-artifact override in YAML | What it affects |
|-------|---------|-------------------------------|-----------------|
| `weight` | `1` | `weight: 10` | Draw probability (higher = more common). Total across all specs is the pool. |
| `base_value` | `5` | `base_value: 5` | Starting value before pushes. Prospecting 2/3 adds +2 each (total +4 at level 3). |
| `starting_instability` | `0` | `starting_instability: 0` | Instability at draw time. |
| `max_instability` | `14` | `max_instability: 14` | Denominator in collapse ratio. Higher = more pushes before collapse risk grows. |
| `instability_growth_min` | `1` | `instability_growth_min: 1` | Minimum instability added per push (before upcycling reduction). |
| `instability_growth_max` | `2` | `instability_growth_max: 2` | Maximum instability added per push (inclusive). |
| `base_gain_min` | `3` | `base_gain_min: 3` | Minimum value gained per push (before upcycling bonus). |
| `base_gain_max` | `5` | `base_gain_max: 5` | Maximum value gained per push (inclusive). |
| `can_evolve` | `undef` (false) | `can_evolve: true` | Whether breakthrough is possible on this spec. |
| `evolution_threshold` | `0.25` | `evolution_threshold: 0.25` | Minimum instability ratio before evolution check is attempted. |
| `evolution_chance` | `0.03` | `evolution_chance: 0.04` | Base probability per push (once threshold met). Upcycling 3 adds +0.02. |
| `evolution_instability_spike` | `3` | `evolution_instability_spike: 2` | Extra instability added on breakthrough (value spike, more exciting signal). |
| `breakthrough_multiplier_min` | `1.5` | `breakthrough_multiplier_min: 1.5` | Minimum multiplier applied to current value on breakthrough. |
| `breakthrough_multiplier_max` | `2.5` | `breakthrough_multiplier_max: 2.0` | Maximum multiplier applied to current value on breakthrough. |
| `state_thresholds.stable` | `0.30` | `stable: 0.35` | Ratio threshold: ratio <= this = "stable". |
| `state_thresholds.strained` | `0.65` | `strained: 0.70` | Ratio threshold: ratio <= this = "strained"; above = "unstable". |
| `decay_modifiers` | *(global defaults)* | *(see below)* | Per-artifact decay curve overrides. |
| `intro` | `''` | Per artifact | Flavor text shown on begin. |
| `signals` | *(none)* | Per stage | Array of flavor texts, randomly selected per push. |
| `collapse` | *(none)* | Per artifact | Array of flavor texts, randomly selected on collapse. |

**Decay modifier defaults** (applied when an artifact omits any field):

| Modifier | Default | What it affects |
|----------|---------|-----------------|
| `fresh_multiplier` | `1.0` | Value multiplier during `fresh` stage (days < settling_day). |
| `settling_multiplier` | `0.75` | Value multiplier floor in `settling` stage. Extrapolated into `fading`. |
| `fading_multiplier` | `0.40` | Floor multiplier once in `fading` stage (value will not drop below this). |
| `settling_day` | `2` | Day number when artifact transitions from `fresh` to `settling`. |
| `fading_day` | `5` | Day number when artifact transitions from `settling` to `fading`. Must be > settling_day. |

### Value tier labels (artifact_value_labels.yml)

**File**: `content/artifact_value_labels.yml`

Display band for an artifact's current value (shed card, prospecting scan).
Presentation only — no game logic, bot policy, or bot JSON reads these labels.
Bots read the raw `decayed_value` off `/shed` instead.

| Field | Default | What it affects |
|-------|---------|-----------------|
| `tiers` | *(see below)* | Ordered list of `{label, max}` bands. The first tier whose `max` is greater than or equal to the value wins, so **keep the list ascending by `max`**. Values above the last tier fall back to that tier's label. |

```yaml
tiers:
  - { label: negligible, max: 5   }
  - { label: low,        max: 10  }
  - { label: middling,   max: 20  }
  - { label: ordinary,   max: 35  }
  - { label: uncommon,   max: 55  }
  - { label: rare,       max: 80  }
  - { label: high,       max: 999 }
```

---

## 3. Collapse Math (hardcoded in Prospecting.pm)

**File**: `lib/MagicMountain/Activity/Prospecting.pm` (collapse check in `push`)

The collapse chance formula is **not** in YAML — it's hardcoded:

```
if ratio > stable_threshold:
    stressed = (ratio - stable_threshold) / (1 - stable_threshold)
    collapse_chance = (stressed³) × 0.80 × collapse_mult
```

`collapse_mult` is a per-season daily modifier (`collapse_chance_mult`,
set by global events; default 1) — events can raise or lower collapse
severity for one day.

Collapse is zero below the stable threshold. Above it the curve is shifted so
stressed=0 at the threshold boundary, stressed=1 at ratio=1.

| Constant | Value | What it affects |
|----------|-------|-----------------|
| Exponent | `3` | How steeply collapse risk accelerates beyond stable. Cubic = low risk early, sharp cliff late. |
| Multiplier | `0.80` | Slightly below 1.0 so stressed=1 gives 80% (not 100%). |
| Min clamp | (none) | Zero at and below stable threshold — no collapse in stable. |
| Max clamp | `1.0` | Caps at 100% (guaranteed collapse). |

---

## 4. Skill Effects (hardcoded in Prospecting.pm and Service/Market.pm)

**Costs** are in `content/skills.yml` — the authoritative source. Current
costs: level 1 = 100, level 2 = 250, level 3 = 500, level 4 = 1000 scrap
(prospecting/upcycling/smuggling have 4 levels; selling has 3).
**Mechanical effects** are hardcoded:

### Prospecting (GEO-SENSE, `Prospecting.pm`)

| Level | Effect | Code location |
|-------|--------|---------------|
| 1 | Trait tags visible in salvage ledger (UI only) | — |
| 2 | `base_value` +2 | `_apply_defaults` |
| 3 | `base_value` +2 more (total +4); `weight` ×2 for artifacts with base_value >= 8 | `_apply_defaults`, `_draw_artifact` |
| 4 | `base_gain_min` and `base_gain_max` each +1 | `_apply_defaults` |

### Upcycling (DEFRAG, `Prospecting.pm`)

| Level | Effect | Code location |
|-------|--------|---------------|
| 1 | Instability growth reduced by 1 (min 1) | `push`, `_upcycling_effects` |
| 2 | Growth reduced by 2; value gain increased by 1 | `push`, `_upcycling_effects` |
| 3 | Growth reduced by 3; value gain increased by 2; evolution_chance +0.02 | `push`, `_upcycling_effects` |
| 4 | Initial instability reduced by the effect-table value (`initial_instability_reduction`, skills.yml — 1, not the skill level; P1.5 fix); growth reduced by 4; value gain increased by 3; evolution_chance +0.02 | `_apply_defaults`, `push`, `_upcycling_effects` |

### Selling (UP-CEL, `Service/Market.pm` and `Prospecting.pm`)

| Level | Effect | Code location |
|-------|--------|---------------|
| 1 | Stop estimate range narrowed from ±20% to ±15% | `Prospecting::stop` |
| 2 | Irritation gain on mismatches eliminated (gain = 0) | `Service::Market::mismatch_irritation_gain` |
| 3 | Match multiplier increased from 1.2× to 1.4×; customer budget range revealed | `Service::Market::match_pricing`; budget reveal via `Service::Market::budget_reveal` |

---

## 5. Market Mechanics (hardcoded in Service/Market.pm)

**File**: `lib/MagicMountain/Service/Market.pm` (economy rules; extracted
from `Activity/MarketVisit.pm` in P2.3 — the activity is a thin dispatcher
owning phases, AP, and persistence).

| Parameter | Value | Code location | What it affects |
|-----------|-------|---------------|-----------------|
| Standing weight coefficient | `1.0 + min(standing, 10) × 0.25` | `weighted_faction` | Higher standing = more likely to see that faction's buyer. |
| Standing price bonus | `+0.05 × standing` per point | `build_customer` | Added to `base_multiplier` for pricing. |
| Match multiplier (sell < 3) | `1.2` | `match_pricing` | × base_multiplier when artifact matches desired_behaviors. |
| Match multiplier (sell >= 3) | `1.4` | `match_pricing` | Same, with Selling skill 3. |
| Mismatch multiplier | `0.5` | `settle_value` | × dynamic multiplier when no behavior match (settle sale). |
| Budget base range | `30 + rand(30)` = 30–59, +5 per standing point | `roll_base_budget`, `base_budget` | Customer soft budget. Absolute = 1.2× this. |
| Irritation threshold | `4` | `build_customer` | Customer storms off when irritation reaches this. |
| Irritation gain per mismatch (sell < 2) | `1` | `mismatch_irritation_gain` | Incremented per mismatch offer. |
| Irritation gain (sell >= 2) | `0` | `mismatch_irritation_gain` | Selling 2 eliminates irritation gain. |
| Settle chance (default) | `0.15` | `build_customer` | Probability customer accepts lowball on mismatch. Per-faction override in YAML. |
| Standing delta (match) | `+2` (`+1` if over soft budget) | `settle_sale` | Standing gained on matched sale. |
| Standing delta (counter / stand_pat) | `+1` | `settle_sale` | Accepted counter or held-firm sale. |
| Standing delta (settle on mismatch) | `+0` | `settle_sale` | Compromised sale earns no standing. |
| Standing bonus (evolved) | `+1` | `settle_sale` | Extra standing if the sold artifact had a breakthrough. |
| Repeat-sale bonuses | `+1` at 2nd+ sale, `+1` at 4th+ sale to the faction | `settle_sale` | Loyalty milestones. |

---

## 6. Faction Definitions (factions.yml)

**File**: `content/factions.yml`

| Field | Meaning | Tuning note |
|-------|---------|-------------|
| `id` | Internal key | Must match keys in `standing` and `faction_sales`. |
| `name` | Display name | Used in UI and Crier. |
| `interests` | Array of trait strings | Matched against artifact `behaviors`. More interests = wider match range. |
| `base_multiplier` | Float | Core pricing scalar. Adjusted by standing bonus (see §5). |
| `settle_chance` | Float (optional) | Per-faction override for settle probability. Falls back to 0.15 if absent. |

---

## 7. Shed & Decay (Model/ShedItem.pm + Activity/Prospecting.pm)

**File**: `lib/MagicMountain/Model/ShedItem.pm` (`apply_daily_decay`),
`lib/MagicMountain/Activity/Prospecting.pm` (estimate ranges at stop/resolve).

| Parameter | Value | Code location | What it affects |
|-----------|-------|---------------|-----------------|
| `estimated_value_min` | `floor(decayed_value × 0.8)` | `Prospecting::stop` | Lower bound shown to player. Selling 1 narrows range (×0.85 instead). |
| `estimated_value_max` | `floor(decayed_value × 1.2)` | `Prospecting::stop` | Upper bound shown to player. Selling 1 narrows (×1.15). |

Decay is applied per item during daily maintenance
(`Service::DailyMaintenance` calls `ShedItem::apply_daily_decay`). The
decay formula and modifier defaults are documented in §2 (decay_modifiers) —
the same defaults live in `ShedItem.pm` as a fallback when an artifact has
no decay_modifiers.

---

## 8. Crier (Crier.pm + crier.yml)

**File**: `lib/MagicMountain/Crier.pm` (priority logic), `content/flavor/crier.yml` (templates)

| Parameter | Value | Code location | What it affects |
|-----------|-------|---------------|-----------------|
| Priority levels | `faction_dominance:5, faction_surge:4, milestone:3, faction_slump:2, season_opening:1, generic:0` | `Crier.pm` | Higher priority messages override lower ones when multiple triggers fire. Global event text outranks all faction-state diffing. |
| Milestone thresholds | `10, 25, 63` (×2.5 each step; the scan loop stops at 100) | `Crier.pm` | Every time artifacts_received crosses a threshold, a milestone message fires. |
| Message templates | All strings in `crier.yml` | Content file | Template variables `{faction}`, `{influence}`, `{count}`, `{influence_gain}` are filled from season state. |

---

## 9. Character Invariants (hardcoded in Model/Character.pm)

**File**: `lib/MagicMountain/Model/Character.pm` (`validate` / `validate_save`)

| Invariant | Enforcement |
|-----------|-------------|
| `score` never decreases | Die on setCol if new value < current value |
| `scrap` >= 0 | Die on setCol if new value < 0 |
| `action_points` <= `action_points_max` | Die on setCol if exceeded |
| `skill_*` columns 0–4 | Die on setCol if out of range |

---

## 10. Account Config

**File**: `MagicMountain.pm` defaultConfig, `magic_mountain.yml`

| Parameter | Default | What it affects |
|-----------|---------|-----------------|
| `admin_email` | `root@localhost` | Shown on the recovery code page as contact for admin token reset. |
| `bcrypt_cost` | `10` | Cost factor for bcrypt token hashing. Higher = slower to verify. |

---

---

## PvP / Rival Pressure

**File**: `MagicMountain.pm` defaultConfig, `magic_mountain.yml`

| Key | Default | What it controls |
|-----|---------|------------------|
| `pvp_enabled` | `1` | Master switch (0 disables the entire pressure system). |
| `pvp_max_stack` | `3` | Max pending pressures per (target, faction) pair. |
| `pvp_cost_corner_market` | `50` | Scrap cost to apply "Corner the Market". |
| `pvp_cost_spoil_lead` | `30` | Scrap cost to apply "Spoil the Lead". |
| `pvp_cost_outbid` | `75` | Scrap cost to apply "Outbid". |
| `pvp_splash_saturation_floor` | `0.50` | Trait-saturation floor applied to both rival and attacker on Corner-the-Market fire. |
| `pvp_splash_standing_loss` | `1` | Attacker's standing loss on Spoil-the-Lead application. |
| `pvp_splash_budget_ratio` | `0.80` | Absolute-budget cap ratio for Outbid (both rival + attacker). |
| `pvp_bot_aggressiveness` | `0.20` | Daily probability each bot presses a qualifying rival. Overridable per-profile in `content/bots.yml`. |
| `pvp_pressure_max_age_days` | `7` | Unfired pressures older than N days are lazily purged on read. No maintenance hook. |

## Onboarding / Progressive Interface

**File**: `MagicMountain.pm` defaultConfig, `magic_mountain.yml`

| Key | Default | What it controls |
|-----|---------|------------------|
| `onboarding_skill_unlock_scrap` | `100` | Scrap threshold before the CERTS (Skills) tab is revealed. Matches the cheapest level-1 skill cost. |

## Quick-Start: What to Tune First

| Goal | Tune this |
|------|-----------|
| Players push more often before stopping | Lower `instability_growth_min/max` or raise `max_instability` in prospecting.yml |
| Collapse feels less punishing | Lower the exponent in the collapse formula (`Prospecting::push`) from 3 to 2 |
| Market feels more dynamic | Raise average `base_multiplier` in factions.yml, or lower `settle_chance` |
| Season feels longer/shorter | Change `default_season_length` in config (or CLI `create-season --length`) |
| Skills feel more impactful | Adjust skill costs in skills.yml, or the hardcoded effect deltas |
| Decay pushes players to sell sooner | Lower `fading_multiplier` or lower `fading_day` in prospecting.yml specs |
| Factions feel more differentiated | Give each faction a distinct `settle_chance` and adjust `interests` |
