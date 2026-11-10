title: Raise the CI job timeout to 15 minutes
labels: risk:C, status:todo
---
Target: .forgejo/workflows/ci.yml

## Context

The golden tests grow: raise `timeout-minutes` of the `ci` job in `.forgejo/workflows/ci.yml` from 10 to 15.

**Operator task.** Class C files (CI, ownership, Makefile, scripts) are changed by the operator or the human, never by
an agent: agents leave `risk:C` tasks alone, and the pipeline's `forge dev push` refuses a branch that touches them. The operator
pushes a branch as `operator` and force-merges the PR.

## Acceptance

- [ ] only `.forgejo/workflows/ci.yml` changes
- [ ] the workflow still runs its full check and the PR check is green

Reference this task in the PR description as `Closes operator/sample-tasks#<this issue number>`.
