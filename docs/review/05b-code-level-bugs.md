# 05b — Latent Bug Hunt: Verified Code-Level Bugs (2026-12-07)

Non-concurrency findings, each independently verified at HEAD. (Concurrency
and state-layer findings are in `05a-concurrency-findings.md`.)

## B1. GET request mutates and consumes state — `Controller/Market.pm:28-36`

`show` (a GET action) reads `$c->{last_sale}` / `$c->{last_message}`, sets
them to `undef`, and calls `$activity->save`. A GET is supposed to be safe
and idempotent. Consequences:

- Any page reload, fragment re-render, browser prefetch, or link-preview
  crawler silently **destroys the "last sale" message** before the player
  reads it.
- Two tabs open on the market race each other's consumption of the message.
- The mood/portrait mapping (:40-45) also lives in the controller (see 03a
  observations) — same area needs a view-model owner.

This is the kind of bug the test suite structurally cannot catch: it would
need a test that renders the market page twice and asserts the message
survives (or a POST-based design that makes the question moot).

## B2. Known bug left in code with an apology comment — `Model/SeasonRecord.pm:116-120`

```perl
# this is an existing bug
# We want show the rank of the current player amoung all the current players
# We need SeasonFinalize to compute 'players_competing'
my $seasonPlayers = 5;
```

The recap's rank variant (`top`/`mid`/`low`) is computed against a hardcoded
5. It "works" only because the default bot count is 5. Any season with a
different player count (human players joining, bot count changed, bots
dropped mid-season) renders the wrong rank tier in the season recap. The
fix requires `SeasonFinalizer` to record `players_competing` — the comment
already names the solution; it was never done.

## B3. Unseeded randomness inside templates — `templates/pawn/broker.html.ep:15,43`

`int(rand(...))` picks flavor text at render time. Same page can render
different text on re-render; behavior is unreproducible and untestable.
(Content selection belongs in the activity/service that builds the view
model.) Full detail in `05a-concurrency-findings.md` §F8.

## B4. Divergent duplicated dispatch guards — three activity controllers

`Controller/Market.pm:87-121`, `Controller/Prospecting.pm:71-104`,
`Controller/Pawn.pm:64-96` each reimplement `_activity_action` with
**divergent** guard logic (agent-reported in 03a, spot-checked: the three
implementations are not identical). Divergent copies of a guard = at least
one controller will eventually accept an action the others reject, or vice
versa. The `Activity` base class exists precisely to own this and doesn't.

## B5. Documentation drift on core constants

`MagicMountain.pm` POD documents session timeout 60 and AP 15; code uses 30
and 20 (agent-reported, 03a). Anyone tuning from the docs tunes the wrong
numbers. (Also relevant to gameplay: the real AP economy is 20/day, not 15.)

## Pattern observation

B1–B4 share one root cause: **no single owner for a decision** (message
consumption, player count, flavor selection, action guards). Each decision
got reimplemented at whichever layer first needed it, and the "existing
bug" comment in B2 is the terminal state of that pattern — someone found
the divergence, couldn't find the owner, and hardcoded around it. This is
the concrete shape of the "bad abstractions" the user suspects.