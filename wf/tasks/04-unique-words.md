title: Report the number of unique words in the CLI report
labels: risk:B, review:agent, status:todo
---
Target: src/wordtools/cli.py, src/wordtools/text.py, tests/

## Context

The report printed by `python -m wordtools` has `lines`, `words` and `slug`. Add a fourth line
`unique: N` with the number of distinct words, compared case-insensitively.

## Acceptance

- [ ] a unit test covers the new line

Reference this task in the PR description as `Closes operator/sample-tasks#<this issue number>`.
