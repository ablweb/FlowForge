# workflow-lab

A local Forgejo environment for testing a CI/CD workflow template that is mounted on an existing project:
branch protection, risk routing by path, CI, notifications, and a private companion repo for tasks.
Step 1 only: no agents, no orchestration, no `.claude/` configuration. The agentForge runtime that used to
live here is now in `../agentForge.old` (its dev Forgejo instance, containers `forge-dev-*`, is untouched).

## Run it

```
make image                 # build localhost/lab-tools:dev (job image)
make up                    # Forgejo :3100, runner, Mailpit :8025, webhook stub :3101
make bootstrap seed        # accounts, repos, protection, hooks (idempotent), then the 5 benchmark tasks
make env-check             # pass/fail table; `lab/env-check.sh quick` skips the PR scenarios (about 10 s)
lab/forgejo.sh down|reset  # reset deletes the volume and .lab/run
```

Mailpit also needs `docker.io/axllent/mailpit` pulled once. Secrets (`.lab/run/<user>.env|hdr`, mode 600) are
never printed; `lab/forgejo.sh api [--as USER] METHOD PATH [JSON]` and `git [--as USER] ...` use them.

## Layout

| Path | What |
|---|---|
| `lab/lab.yml` | declarative config: accounts, risk classes (path globs), repos, protection, hooks |
| `lab/forgejo.sh` | up, down, status, reset, api, git (adapted from agentForge `dev-forge.sh`) |
| `lab/bootstrap.sh` | idempotent provisioning from `lab.yml` |
| `lab/seed-tasks.sh`, `lab/tasks/` | five benchmark tasks as issues of `sample-tasks` |
| `lab/receiver.py` | webhook stub (Discord-shaped payloads), log in `.lab/run/receiver/receiver.jsonl` |
| `lab/env-check.sh` | verification table; scenarios run on scratch repos, never on `sample-app` |
| `sample-app/` | the sample project (`make ci`, `make ci-fast`), pushed as the first commit of `lab-owner/sample-app` |
| `tasks-repo/` | initial content of `lab-owner/sample-tasks` (README, issue template) |
| `docs/findings.md` | results of the "to be tested" list and the gaps found |

## Identities

`lab-admin` (scripts only) · `lab-owner` (human proxy, owns both repos, class C approver, force-merge) ·
`bot-dev` (branches, PRs, task labels) · `bot-review` (PR reviews, no tasks repo) · `bot-merge` (merges, system only).

## Risk routing

`lab.yml` `risk:` maps path globs to a class; `lab/cfg.py codeowners` renders `sample-app/CODEOWNERS` from it
(Forgejo reads CODEOWNERS lines as Go regexes). A = docs/tests, no review. B = `src/**`, bot-review must review.
C = CI, `.claude/**`, CODEOWNERS, Makefile, scripts: lab-owner must review. See `docs/findings.md` for what is and
is not enforced by Forgejo itself.
