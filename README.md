# workflow

A local Forgejo environment for testing a CI/CD workflow template that is mounted on an existing project:
branch protection, risk routing by path, CI, notifications, and a private companion repo for tasks.
Step 1 only: no agents, no orchestration, no `.claude/` configuration. The agentForge runtime that used to
live here is now in `../agentForge.old` (its dev Forgejo instance, containers `forge-dev-*`, is untouched).

## Run it

```
make image                 # build localhost/wf-tools:dev (job image)
make up                    # Forgejo :3100, runner, Mailpit :8025, webhook stub :3101
make bootstrap seed        # accounts, repos, protection, hooks (idempotent), then the 5 benchmark tasks
make env-check             # pass/fail table; `wf/env-check.sh quick` skips the PR scenarios (about 10 s)
wf/forgejo.sh down|reset  # reset deletes the volume and .wf/run
```

Mailpit also needs `docker.io/axllent/mailpit` pulled once. Secrets (`.wf/run/<user>.env|hdr`, mode 600) are
never printed; `wf/forgejo.sh api [--as USER] METHOD PATH [JSON]` and `git [--as USER] ...` use them.

## Layout

| Path | What |
|---|---|
| `wf/wf.yml` | declarative config: accounts, risk classes (path globs), repos, protection, hooks |
| `wf/forgejo.sh` | up, down, status, reset, api, git (adapted from agentForge `dev-forge.sh`) |
| `wf/bootstrap.sh` | idempotent provisioning from `wf.yml` |
| `wf/forge` | the only forge access an agent gets: fixed verbs per role (`dev`, `review`), no merge, no status, no comment-only review |
| `wf/seed-tasks.sh`, `wf/tasks/` | five benchmark tasks as issues of `sample-tasks` |
| `wf/receiver.py` | webhook stub (Discord-shaped payloads), log in `.wf/run/receiver/receiver.jsonl` |
| `wf/env-check.sh` | verification table; scenarios run on scratch repos, never on `sample-app` |
| `sample-app/` | the sample project (`make ci`, `make ci-fast`), pushed as the first commit of `operator/sample-app` |
| `tasks-repo/` | initial content of `operator/sample-tasks` (README, issue template) |
| `docs/findings.md` | results of the "to be tested" list and the gaps found |

## Identities

`wf-admin` (scripts only) · `operator` (human proxy, owns both repos, class C approver, force-merge) ·
`bot-dev` (branches, PRs, task labels) · `bot-review` (PR reviews, no tasks repo) · `bot-merge` (merges, system only).

## Risk routing

`wf.yml` `risk:` maps path globs to a class; `wf/cfg.py codeowners` renders `sample-app/CODEOWNERS` from it
(Forgejo reads CODEOWNERS lines as Go regexes). A = docs/tests, no review. B = `src/**`, bot-review must review.
C = CI, `.claude/**`, CODEOWNERS, Makefile, scripts: changed by the operator or the human only (never by an agent). They
are protected files: only operator's force-merge gets them in, and `wf/forge dev push` refuses an agent branch touching them.
See `docs/findings.md` for what is and is not enforced by Forgejo itself.
