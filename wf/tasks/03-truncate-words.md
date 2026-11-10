title: Let truncate() cut at a word boundary
labels: risk:B, status:todo
---
Target: src/wordtools/text.py, tests/test_text.py

## Context

Follow-up of the truncate() task (the previous one, already merged): add a keyword `word_boundary=False`
to `truncate`. When true, the cut happens at the last space that still fits, so no word is split; if the
first word alone does not fit, fall back to the plain cut. Reuse the existing function and tests.

## Acceptance

- [ ] new unit tests next to the existing truncate tests
- [ ] existing behaviour with `word_boundary=False` is unchanged
- [ ] `make ci` is green

Reference this task in the PR description as `Closes operator/sample-tasks#<this issue number>`.
