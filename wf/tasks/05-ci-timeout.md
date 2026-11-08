title: Give the CI job a timeout and cancel superseded runs
labels: risk:C, status:todo
---
## Context

Add `timeout-minutes: 10` to the `ci` job and a `concurrency` group per pull request that cancels
in-progress runs, both in `.forgejo/workflows/ci.yml`.

**Operator task.** Class C files (CI, ownership, Makefile, scripts) are changed by the operator or the human, never by
an agent: agents leave `risk:C` tasks alone, and the pipeline's `forge dev push` refuses a branch that touches them. The operator
pushes a branch as `operator` and force-merges the PR.

## Acceptance

- [ ] only `.forgejo/workflows/ci.yml` changes
- [ ] the workflow still runs `make ci` and the PR check is green

Reference this task in the PR description as `Closes operator/sample-tasks#<this issue number>`.
