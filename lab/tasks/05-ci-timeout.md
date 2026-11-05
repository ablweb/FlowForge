title: Give the CI job a timeout and cancel superseded runs
labels: risk:C, status:todo
---
## Context

Add `timeout-minutes: 10` to the `ci` job and a `concurrency` group per pull request that cancels
in-progress runs, both in `.forgejo/workflows/ci.yml`. This is a CI file: a human approves it.

## Acceptance

- [ ] only `.forgejo/workflows/ci.yml` changes
- [ ] the workflow still runs `make ci` and the PR check is green

Reference this task in the PR description as `Closes lab-owner/sample-tasks#<this issue number>`.
