# 06 — Process & Tooling Observations (2026-12-07)

Context: the user noted "the way I develop with LLMs has changed a lot since
I started." The repo's development infrastructure shows the "since I
started" state. These observations feed ACTION_ITEMS.md.

## P1. A full review pipeline exists — and was abandoned mid-run

`.arch-review/` (Oct 14–15) contains an automated architecture review
harness: per-module findings (7,890 lines of JSON across ~80 modules),
open-questions file, digest staging for synthesis. The synthesis run log
ends with `dry_run=1 ... dry-run complete` — **the final synthesis was never
executed**, and the repo's last commit is Oct 18. The pipeline produced
excellent raw material (it even found the `pawn/broker.html.ep` rand()
leak independently — see `questions.md`) but nothing converted into tracked
action items.

Lesson for the workflow: review output needs a forced landing step (action
items → issues → commits), or it is archaeology.

## P2. Documentation mass exceeds working memory

- `GAME_ARCHITECTURE.md`: 128 KB single file.
- `docs/`: 30 entries — three tone guides, three events docs, two dominance
  proposals, a drift report overlapping GAME_ARCHITECTURE.md, an empty
  `plans/`.
- `AGENTS.md` itself documents gates (ci-check, 85% coverage, TUNING.md
  updates) that CI does not run (CI = prove + walkthrough only).

For an LLM-assisted workflow, doc mass is not neutral: every oversized doc
is a context tax and a staleness liability. The docs describe a quality bar
the automated pipeline does not enforce.

## P3. Quality gates are local-only and relative

- `make ci-check` (test-budget, walkthrough, perlcritic, verify) runs on the
  developer machine; GitHub Actions runs `prove -l t` + walkthrough.
- The test-budget gate is relative to a stale baseline (Aug 13) with a soft
  warning — it cannot fail on drift alone.
- The 85% coverage gate (`make verify-coverage`) is not in CI at all.
- Result: the documented bar and the enforced bar diverge; "CI green" means
  less than the docs claim.

## P4. Dead weight at repo root

Untracked scratch files from prior sessions (`arch-violations.md`,
`scan_instructions.txt`, `howto-deligate.md`, `.arch-review/`, `.pi/`)
accumulate at root. Minor, but they blur what is product vs. what is
workspace.

## P5. The delegate-implement flow exists but gameplay changes need it

`howto-deligate.md` documents the planning → plan-analyze → delegate →
verify pipeline. Any gameplay rework recommended by this review (chunk 04)
should flow through it — the infrastructure is already there; it just needs
a real target.

## Summary

The development *machinery* (reviews, budgets, gates, delegation docs) is
more elaborate than the development *follow-through*. The highest-leverage
process fix is small: make the enforced bar equal the documented bar (CI
runs the gates that exist), and give every review a mandatory action-item
landing step.