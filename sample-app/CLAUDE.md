# wordtools

- You work in a git worktree with no network and no access to the forge: never fetch, pull or push, never look for credentials.
- Before every commit run `make ci-fast`. CI runs the full `make ci` (adds the slow golden tests in `tests/slow/`).
- Edit only `src/`, `tests/`, `docs/` and top-level `*.md`. CI, ownership, `Makefile`, `scripts/`, `.claude/` and this file
  belong to the operator; never change them.
- Commit on a branch named `agent/t<N>` for task N: `git switch -c agent/t<N>` with no start-point (`.git/config` is
  read-only). Stage files by name: the sandbox leaves empty dotfiles in the tree.
- Finishing starts the pipeline by itself: push, PR, CI, merge after the review. If CI fails you get the log back.
