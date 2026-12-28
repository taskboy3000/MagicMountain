# ProspectBoy 3000 — AGENTS.md

Multiplayer push-your-luck web game. Prospect artifacts → push for value →
sell to factions. Seasonal (~30 day) tournaments. Structure and invariants:
`ARCHITECTURE.md`. Design decisions and future states: `DECISIONS.md`.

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

**Perl backend owns all decisions, game logic, URLs, state.** Templates
iterate data structures blindly. JS fetches JSON, sets innerHTML, delegates
clicks via `data-*`. Never hardcode a URL or game rule outside the backend.

**Controllers MUST NOT** implement game rules, calculate derived state, build
recs, assemble narrative, determine navigation policy, or mutate domain
objects except through model/service APIs. They extract HTTP params, dispatch
to services/activities, stash, render. Per-module constraints:
`ARCHITECTURE.md` §3 (boundary table) and §4 (activity system).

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
work: the `url_for` override in `Controller.pm` prepends the proxy prefix to
every generated URL. Name routes `<resource>#<action>` (`player#show`,
`market#offer`) so bare path strings stand out. Controllers compute URLs and
stash them; services receive pre-computed URL strings — NEVER call `url_for`
inside a service.

**data-attribute to POST body**: camelCase dataset key → snake_case param
name. `data-shed-item-id="abc"` → `body.shed_item_id = "abc"`.

**Bots take turns via external command only**: Bots run via `Command::bot_turn`
(`perl -Ilib script/mountain bot-turn [bot-id]`), not in-process dispatch.
`Command::simulate` is a dev/test carve-out.

---

## Conventions

- **Reproduce before fixing**: never fix a hypothesized cause; prove where
  the failure occurs with a test first.
- **Gates**: `make ci-check` before every push; `make verify` after every
  implementation session (for full proof, the `@post-verify` agent);
  `make indent && make clean` and `make cover && make report` (85%+) before
  commit.
- **Tests**: `Test::Mojo` integration; set up state with Model objects
  (`->create`, `->save`) in tempdirs — never `write_file` to `*.json`.
  Season lifecycle tests (creation, finalization, catch-up, bot seeding) must
  reach the code through production entry points (`ensureActiveSeason`,
  `seed_bots`, `catch_up_missed_cycles`, `SeasonFinalizer::finalize`,
  `SeasonManager::ensure_season`); direct model construction is fine for
  preconditions and domain-unit tests but must not be the only coverage.
- **Regression tests**: every fixed bug gets a regression test (that is the
  "reproduce before fixing" rule made durable). `make mutate` is the
  behavior-gate backstop for the economy modules: `t/mutation_catalog.yml`
  seeds mutations into PawnCalculator / Service::Market pricing /
  Prospecting push math, and every mutation must be caught by the suite
  (survivors = missing gates). Add a catalog entry alongside any economic
  rule change; equivalent mutants (no observable behavior change) are
  documented in the catalog, not left as guaranteed survivors. Run
  `make mutate` before pushing gameplay-economy changes; it is not part of
  the default `ci-check`.
- **Walkthrough**: every endpoint change updates `bin/walkthrough`.
- **TUNING.md**: update `docs/TUNING.md` when changing defaults or content
  YAML.
- **JavaScript**: ES2015+, `'use strict'` at file scope, no IIFE, `let`/`const`
  only, arrow functions for callbacks, `URLSearchParams` for dynamic query
  params. Zero inline JS in templates — all JS in `public/js/`. JS owns only
  UI glue (DOM, delegation, fetch); URLs come from DOM attributes or server
  JSON, never a JS global. Fetches expecting JSON must send
  `Accept: application/json` (controllers use `respond_to`).
- **Chrome is forensic-only**: ad-hoc UI inspection via headless Chrome + CDP
  (binary: `/Applications/Google Chrome.app/Contents/MacOS/Google Chrome`;
  never attach to the user's regular session — always a separate
  `--user-data-dir`). Committed tests must stay headless and browser-free.
- **State files before writing**: for non-trivial changes, name the affected
  files and call path before coding; a human reviews for layer violations.
- **Plan before build**: "make a plan" means a plan only — no code, no tests,
  no edits — until explicit approval.
- **Commit discipline**: never commit without review; group related changes;
  message = reason first, then summary.
- **Completion checklist**: route exercised, stash vars verified, new methods
  tested, no State internals accessed, transcript through `_log_event`,
  `ARCHITECTURE.md` §3 boundary table updated for new/changed responsibilities,
  tests pass reported.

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

Per-module constraints live in `ARCHITECTURE.md` §3 (boundary table with
enforcement markers, base model constraints, immutable records). The
mechanically checked invariants live in `t/architecture.t`; `make verify`
runs the structural gates. When a module gains, loses, or changes a
responsibility, update §3 and run `/arch-review`.

Project-specific agent/skill overrides live in `.opencode/`; shared
cross-project definitions in `~/.config/opencode/`.

---

## Source of Truth

| Concern | Authority |
|---------|-----------|
| Game design & future states | `docs/` + `DECISIONS.md` |
| Codebase structure & invariants | `ARCHITECTURE.md` |
| Module boundary rules | `ARCHITECTURE.md` §3 + `t/architecture.t` |
| Conventions & standards | This file |