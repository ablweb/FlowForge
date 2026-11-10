title: Add truncate() to wordtools.text
labels: risk:B, status:todo
---
Target: src/wordtools/text.py, tests/test_text.py

## Context

Add `truncate(text, width, suffix="...")` to `src/wordtools/text.py`. Text no longer than `width` is
returned unchanged; longer text is cut so the result, suffix included, is exactly `width` characters.
Raise `ValueError` when `width` is smaller than the suffix.

## Acceptance

- [ ] unit tests in `tests/test_text.py` cover every branch
- [ ] `make ci` is green (coverage threshold included)

## Out of scope

The command line.

Reference this task in the PR description as `Closes operator/sample-tasks#<this issue number>`.
