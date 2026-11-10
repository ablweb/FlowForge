title: Show the most frequent words with --top N
labels: risk:B, status:todo
---
Target: src/wordtools/, tests/

## Context

Add an option `--top N` to the CLI (`python -m wordtools --top 3`) that prints, after the usual report, one line per word
for the N most frequent words: `<word> <count>`, most frequent first, ties in alphabetical order, case-insensitive. When
N is larger than the number of distinct words, print them all. A value that is not a positive integer exits with status 2
and a message on stderr.

## Acceptance

- [ ] a unit test for the common case
- [ ] `make ci` is green

Reference this task in the PR description as `Closes operator/sample-tasks#<this issue number>`.
