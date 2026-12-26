# ProspectBoy 3000 — AGENTS.md

Multiplayer push-your-luck web game. Prospect artifacts → push for value →
sell to factions. Seasonal (~30 day) tournaments. See `GAME_ARCHITECTURE.md`.

---

## Quick Reference

```bash
bash start.sh                  # dev server on :9000
perl bin/walkthrough           # end-to-end loop
make ci-check                  # tests + walkthrough + perlcritic
make cover && make report      # coverage (85%+ required)
perl -Ilib script/mountain advance-day   # manual day rollover
perl -Ilib script/mountain bot-turn [bot-id]  # run bot turn(s)
```

---

## Architecture Rules

**Perl backend owns all decisions, game logic, URLs, state.** Templates iterate
data structures blindly. JS fetches JSON, sets innerHTML, delegates clicks via
`data-*`. Never hardcode a URL or game rule outside the backend.

**Controllers MUST NOT** implement game rules, calculate derived state, build
recs, assemble narrative, determine navigation policy, or mutate domain objects
except through model/service APIs. They extract HTTP params, dispatch to
services/activities, stash, render.

**Services** for extracted logic live in `lib/MagicMountain/Service/`.

**Activities** subclass `MagicMountain::Activity`. Declare `transitions`,
implement one handler per action. Dispatch via `$activity->dispatch($char, $action)`.
Handlers own all persistence (saves, deletes, FK management). Transcript writes
use inherited `_log_event($char, \%data)` — never `$self->app->transcript`.

**Models** subclass `MagicMountain::Model`. Declare `columns`, use
`getCol`/`setCol` accessors. Never access `$self->{row}` directly outside the
model class.

**All URLs through url_for**: Controllers AND templates MUST generate every
URL via `url_for('named_route')` — never hardcode a path string like
`'/market/send_away'`. This is what makes reverse-proxy sub-path deployment
work: the `url_for` override in `Controller.pm` prepends the proxy prefix
to every generated URL. Hardcoded paths bypass the override and break behind
the proxy.

**Name routes consistently**: Use `<resource>#<action>` style names
(`player#show`, `market#offer`) so that bare path strings like `'/game'`
don't blend in with route names like `game`. A hardcoded `'/game'` jumps
out when all references are `url_for('game#show')`.

**Controllers compute URLs, templates render them**: Controllers call
`$self->url_for('route_name')` and stash the result. Services receive URLs
as pre-computed strings passed from the controller — NEVER call url_for
inside a service. This keeps URL construction in the controller layer where
it belongs.

**data-attribute to POST body**: camelCase dataset key → snake_case param name.
`data-shed-item-id="abc"` → `body.shed_item_id = "abc"`.

**Bots take turns via external command only**: Bots run via `Command::bot_turn`
(`perl -Ilib script/mountain bot-turn [bot-id]`), not via in-process sync dispatch.
This is the only production path. `Command::simulate` is a dev/test tool carved out
from this rule.

---

## Conventions

- Do not fix a hypothesized cause. First reproduce the reported failure and use a
  test to prove where it occurs.
- **CI check**: `make ci-check` before every `git push` — catches test failures,
  walkthrough regressions, and perlcritic violations before they reach CI.
  `make verify` is the faster post-implementation gate (structural checks only).
- **Formatting**: `make indent && make clean` before commit.
- **Coverage**: `make cover && make report` before commit (85%+).
- **Tests**: `Test::Mojo` integration. Use Model objects (`->create`, `->save`)
  to set up state in tempdirs — never `write_file` to `*.json`.
- **Chrome for forensic analysis only — never a committed test dependency**:
  Chrome is available on this host (10.0.0.120, macOS). Use it for deeper
  forensic analysis of the UI and game play (visual inspection, rendering
  checks, interaction playback, screenshots, DOM/network capture). Do NOT make
  committed tests depend on Chrome: automated/CI tests must remain headless,
  browser-free (e.g. `Test::Mojo` + `bin/walkthrough`). Chrome is an ad-hoc
  diagnostic tool for agents and humans, not part of the test suite.
  - Binary: `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome`
    (Chrome 159, verified 2026-12-26). Node v24 is installed; puppeteer and
    playwright are NOT — drive Chrome via raw CDP over WebSocket, or
    `npx puppeteer` if a library is worth fetching.
  - The user's regular Chrome session runs on this host. NEVER attach to,
    kill, or reuse it. Always launch a separate headless instance with its own
    profile dir:
    `"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --remote-debugging-port=9222 --user-data-dir=$TMPDIR/chrome-forensic-profile --no-first-run about:blank &`
  - Verify CDP is up via `curl http://127.0.0.1:9222/json/version` (CDP 1.3);
    kill the probe with `pkill -f chrome-forensic-profile` when done.
  - Point it at the dev server (`bash start.sh`, http://127.0.0.1:9000/) when
    inspecting live game play.
- **Walkthrough**: Every endpoint change updates `bin/walkthrough`.
- **TUNING.md**: Update `docs/TUNING.md` when changing defaults or content YAML.
- **State files before writing**: For non-trivial changes, name the affected files
  and call path before code. Human reviews for layer violations.
- **Post-verify**: Run `make verify` after every implementation session.
  For full proof, trigger the `@post-verify` agent which reads the diff,
  runs simulations, and produces a pass/fail report.
- **Commit discipline**: Never commit without review. Group related changes.
  Message: reason first, then summary of changes.
- **Plan before build**: When the user says "make a plan," produce only a plan — no code, no tests, no file edits. Wait for explicit approval (e.g. "implement it") before writing any code. Plans may be reviewed by other agents before approval.
- **Season lifecycle tests exercise production entry points**: Tests that verify season creation, finalization, catch-up maintenance, or bot seeding MUST call the actual production methods (`ensureActiveSeason`, `seed_bots`, `DailyMaintenance::catch_up_missed_cycles`, `SeasonFinalizer::finalize`, `SeasonManager::ensure_season`). Direct model construction (`->create(id => ..., ...)->save`) is acceptable for domain-unit tests (policies, pure functions) and for pre-condition setup, but must not be the only coverage for lifecycle paths. Each lifecycle code path must have at least one test that reaches it through its production caller.
- **Completion checklist**: Route exercised, stash vars verified, new methods
  tested, no State internals accessed, transcript through `_log_event`,
  `GAME_ARCHITECTURE.md` boundary tables updated for new/changed
  responsibilities, tests pass reported.
- **JavaScript: ES2015+**. `'use strict'` at file scope, no IIFE. `let`/`const`
  only, never `var`. Arrow functions for anonymous callbacks.
  `URLSearchParams` for dynamic query params, never string concatenation.
- **Zero inline JS in templates**. All JS in external files under `public/js/`.
  URLs come from DOM attributes (`data-*`, `form action`, `<a href>`) or server
  JSON responses — never from a JS global like `_G`.
- **JS owns only UI glue**: DOM manipulation, event delegation, fetch. The
  backend owns all routing, game logic, and URL generation.
- **Fetch JSON always needs `Accept: application/json`**: Controllers use
  `respond_to(json => ...)` which checks the `Accept` header. Any `fetch()` that
  expects JSON back must include `'Accept': 'application/json'` in its headers.
  HTML fragment fetches do not need it.

---

## Model Usage (MagicMountain::Model)

### Key Patterns

| Operation | Code |
|-----------|------|
| Create | `my $r = $model->create(col => $val); $r->save;` |
| Read one | `my $r = $model->get($uuid)` — returns new object sharing C<table> |
| Read many | `my @rows = @{ $model->find(sub { $_[0]->{col} eq $val }) }` |
| Update | `$r->setCol('col', $newval); $r->save;` |
| Delete | `$model->delete($uuid)` |
| Batch delete | `$model->delete_many(@$uuids)` — one write; unknown ids ignored; returns count removed |

### Critical: `create()` Does Not Generate an ID

**`create()` only creates the object in memory — the UUID is generated
inside `save()`.** This means `getCol('id')` returns **undef** until the
first `save()`:

```perl
my $r = $model->create(col => $val);
say $r->getCol('id');   # undef — no ID yet!
$r->save;
say $r->getCol('id');   # now valid
```

**Always persist the parent before reading its ID:**

```perl
# WRONG: reads ID before it exists
$child->setCol('parent_id', $parent->getCol('id'));
$parent->save;

# RIGHT: save first, then read the generated ID
$parent->save;
$child->setCol('parent_id', $parent->getCol('id'));
```

### Critical: `get()` Returns a Row Copy

`$model->get($id)` returns a new object whose C<row> is a **shallow copy**.
C<setCol> writes to the copy, not to the shared table. C<save> copies the row
back to the table AND writes the full file. This means:

  - **Single-record update**: use `setCol` + `save` as normal.
  - **Batch update**: use `setCol` + `sync_row` per item, then one `save_table`.

### Batch Update Pattern (avoids N full-table writes)

```perl
my $model = $self->app->some_model;
$model->load;
for my $id (keys %{ $model->table }) {
    my $item = $model->get($id) or next;
    $item->setCol('field', $new_value);
    $item->sync_row;        # copy row back to table (no write)
}
$model->save_table;          # one write for all changes
```

### Banned

  - `$model->table->{$id}` — bypasses column validation. Use `get` + `setCol`.
  - `$model->_saveTable` — private. Use `$model->save_table`.
  - Mutating `->table` outside model classes (delete/assign rows, calling
    `_saveTable`) is mechanically enforced by `t/architecture.t`. Read-only
    iteration (`keys %{ $model->table }` for batch loops) is allowed.

---

## Module Boundaries

Per-module boundary rules live in `GAME_ARCHITECTURE.md` §4 — the Module
Boundary Table, plus the Base Model Constraints and Immutable Record Models
subsections. The invariants that are mechanically checked live in
`t/architecture.t`; `make verify` runs the structural gates. When a module
gains, loses, or changes a responsibility, update §4 and run `/arch-review`.

### Global config (`~/.config/opencode/`)

The global config directory holds shared definitions that apply across
projects (not just this one):

| Directory | Purpose |
|-----------|---------|
| `agents/` | Custom subagent types (arch-reviewer, completion-checker, impl-reviewer) |
| `commands/` | Slash commands (e.g. `/implement`, `/arch-review`) |
| `skills/` | Automated workflows (perl-check, planning, implement, plan-analyze) |

These match the same named directories under this project's `.opencode/`,
where project-specific overrides live (agents, skills).

---

## Source of Truth

| Concern | Authority |
|---------|-----------|
| Game design | `docs/` + `GAME_ARCHITECTURE.md` |
| Codebase structure | `GAME_ARCHITECTURE.md` (directory layout) |
| Module boundary rules | `GAME_ARCHITECTURE.md` §4 — see section above |
| Conventions & standards | This file |
