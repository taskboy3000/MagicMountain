# 05a — Latent Bug Hunt: Concurrency & State Layer (2026-12-07)

Targeted hunt into the maintenance/bot/persistence layer, the area with the
most complex machinery. All findings verified against code at HEAD.

## F1. No file locking anywhere in lib/ (verified: zero `flock` matches)

`Model::_saveTable` (Model.pm:129–159) does read-modify-write on JSON files
with atomic `rename` and a per-process version check (`save()` at Model.pm:187
reloads if `_loaded_version != disk version`). Within one process this is
sound. **Across processes there is no coordination**: two processes can both
pass the version check, both write, last-writer-wins → lost updates.

Admin commands that write models directly while the daemon may be running:
`Command/add_bot.pm`, `Command/create_account.pm`, `Command/create_season.pm`,
`Command/disable_account.pm`, `Command/simulate.pm`. Running any of these
against a live `data/` dir is an unguarded concurrent write.

## F2. Maintenance state is in-memory only — single-process assumption

`MagicMountain::Maintenance` holds `next_run`, `in_maintenance`,
`bot_window_open`, `bot_window_opened_at` as plain Moo attributes
(Maintenance.pm:13–22). The 60-second recurring timer
(MagicMountain.pm:466–469) runs **in every app process** (skipped only in
test mode).

Current deployment is single-process (`start.sh` → `script/mountain daemon`),
so this works today. But the moment anyone runs hypnotoad with >1 worker (the
sibling-project convention per ~/src/AGENTS.md), each worker gets its own
maintenance timer and its own bot-window flag: **N workers → N concurrent
bot-turn subprocesses → N rollovers per day**. There is no leader election,
no lock file, no persisted window state. This is a latent scale bug with no
guardrail or documentation marking the single-writer constraint.

## F3. Rollover does not wait for the bot subprocess to die

Two paths force-close the bot window:

1. Deadline timer (Service/DailyMaintenance.pm:220–228): `kill('TERM',
   $bot_turn_pid)` then **immediately** `$maint->_rollover`. The bot process
   is not reaped or awaited.
2. Watchdog (Maintenance.pm:117–131): fires on the next 60 s tick when the
   window overruns, force-rolls over with the bot grandchild **possibly
   still alive and still making HTTP calls**.

Consequence: bot actions can land on the daemon *after* the day/season has
rolled over — spending AP in the new day, acting on moved-on characters.
Double-rollover is guarded (`_rollover` no-ops when window closed,
Maintenance.pm:86), but post-rollover bot actions are not fenced anywhere
found so far.

## F4. Subprocess completion callback ignores `$err`

Service/DailyMaintenance.pm:207–212: `sub ($subprocess, $err, @results)` —
`$err` is never inspected; fork/exec failures (the callback `die`s on fork
failure, line 193) surface only as `exit code -1` in a log line, then
rollover proceeds regardless. Tolerable behavior, but the failure mode is
invisible.

## F5. Bot subprocess reads files while daemon writes

`Command/bot_turn.pm` loads `$app->characters` from disk directly (for
decision inputs) while the daemon is concurrently mutating those files via
the HTTP path. Bot *writes* go through HTTP with `bot_service_token` (good —
the daemon stays the single writer), but the bot's *reads* are uncoordinated
stale reads. Decisions can be made against yesterday's state mid-window.

## F6. Partial secret logged at debug level

`MagicMountain.pm:369–372` logs the first 16 characters of the first session
secret at debug level. Visible in every test run's output and in any log file
written at debug level. Should be removed or fully masked.

## F7. Debug logging on during tests

No `MM_LOG_LEVEL` override for test mode; every suite run emits model
save/load debug lines (and F6's secret material). Noise + slow + F6.

## F8. Game logic leaking into the pawn template (architecture violation with bug surface)

`templates/pawn/broker.html.ep` — templates must iterate data structures
blindly (AGENTS.md), but this one:

- Line 15, 43: picks random flavor text itself via
  `$self->app->pawn->content_data->{...}[int(rand(...))]` — content selection
  is game logic, and `rand()` in a template is **unseeded and per-render**:
  the same page re-renders with different text, it is not reproducible, and
  no test can assert on it deterministically.
- Lines 30–34: calls `$calc->has_banned_items($ch)` — a **game rule**
  (whether the "Offer Another" button appears) decided in the template.
- Inline `style=` attributes throughout (style-boundary violations, separate
  concern).

This is the clearest single example of the bad-abstraction pattern: the pawn
activity doesn't hand the template a finished view model, so the template
reaches into the app and re-derives state.

## Severity assessment

| # | Finding | Severity | Likelihood today |
|---|---------|----------|------------------|
| F2 | Multi-worker maintenance stampede | High if scaled | Latent (single-process today) |
| F3 | Bot acts post-rollover | Medium | Occurs whenever window times out |
| F1 | Admin CLI vs live daemon writes | Medium | Operator error away |
| F5 | Bot stale reads | Low-Medium | Every bot window |
| F4 | Silent fork failure | Low | Rare |
| F6/F7 | Secrets/debug noise in logs | Low (local game) | Every run |

## Recommended direction (for ACTION_ITEMS.md)

1. Persist the maintenance window state (one small JSON file) and guard
   window-opening with an atomic create/lock so multi-process deployment is
   safe — or hard-enforce and document single-process.
2. Reap the bot subprocess before rollover (waitpid with timeout), and/or
   have the daemon reject/queue bot actions whose season-day predates the
   rollover.
3. Add `flock` around `_saveTable`, or a single-writer queue, before any
   multi-process deployment or concurrent admin command use.
4. Delete F6 logging; set test log level to error/warn.