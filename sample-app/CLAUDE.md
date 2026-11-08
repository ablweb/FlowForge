# wordtools

- Python 3.11, standard library only. Code in `src/wordtools/`, tests in `tests/` (`unittest`); `tests/slow/` holds golden
  tests that only CI runs.
- Lint: no tabs, no trailing whitespace, lines up to 120 characters, no unused imports. Coverage must stay at 100 %.
- `make ci-fast` (lint and the fast tests) runs when a developer finishes; CI runs the full `make ci`.
- CI, ownership, `Makefile`, `scripts/`, `.claude/` and this file belong to the operator.
