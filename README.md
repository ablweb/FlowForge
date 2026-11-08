# workflow

A local Forgejo environment for testing a CI/CD workflow template that is mounted on an existing project:
branch protection, risk routing by path, CI, notifications, and a private companion repo for tasks.
Phase 2 (native baseline) is built; its model-free checks pass (39 rows, 2026-11-08): the operator's main Claude Code session hands tasks to developer and
reviewer subagents that have file tools only (no shell, no git) and may read and write only `src/`, `tests/`, `docs/` and
top-level `*.md`; when one finishes, a hook starts the pipeline (commit, push, PR, CI, merge after review). See `docs/phase2.md`. No dispatcher yet. The agentForge runtime that used to live here is now in
`../agentForge.old`.

## Read this first

| Document | What it gives |
|---|---|
| [docs/GLOSSARY.md](docs/GLOSSARY.md) | Every term, defined once |
| [docs/COMPONENTS.md](docs/COMPONENTS.md) | What exists and what each part does |
| [docs/RULES.md](docs/RULES.md) | The rules and what enforces each |
| [docs/review.md](docs/review.md) | What the two benchmark tests show: what the agents received and what they cost |
| [docs/phase2.md](docs/phase2.md), [docs/findings.md](docs/findings.md) | Long records: design, checks, results, forge findings |
| `docs/data/` | `benchmarks.xml` (both tests) and the raw result tables |

## Run it

```
make image                 # build localhost/wf-tools:dev (job image)
make up                    # Forgejo :3100, runner, Mailpit :8025, webhook stub :3101
make bootstrap seed        # accounts, repos, protection, hooks (idempotent), then the 6 benchmark tasks
make env-check             # pass/fail table; `wf/env-check.sh quick` skips the PR scenarios (about 10 s)
wf/forgejo.sh down|reset  # reset deletes the volume and the state folder
```

Mailpit also needs `docker.io/axllent/mailpit` pulled once. Secrets (`~/.local/state/wf/run/<user>.env|hdr`, mode 600,
outside every project) are never printed; `wf/forgejo.sh api [--as USER] METHOD PATH [JSON]` and `git [--as USER] ...` use them.

## Using the workflow (operator)

- Mount the template on a project (`wf/mount.sh PROJECT_DIR OWNER/REPO`), open the project in the Claude Code app and hand tasks
  to the agents: `Task #N: <title>. <body>` to the developer, `Review task #N.` to the reviewer.
- **Run your session in default permission mode, never auto.** Subagents inherit an auto session's mode, which overrides their
  `permissionMode: dontAsk`, and the agents' restriction (read and write only `src/`, `tests/`, `docs/`, top-level `*.md`) then
  does not apply: in a live probe an agent of an auto session read the token folder and wrote into the home folder. Accept-edits
  and bypass modes are not tested; do not use them either.
- Inside the project Claude Code allows reads unless a rule denies them, so `settings.json` denies infrastructure by name (class C
  paths and `.git`). Those denies also apply to your own session's Read tool; read such files from your shell.

## Layout

| Path | What |
|---|---|
| `wf/wf.yml` | declarative config: accounts, risk classes (path globs), repos, protection, hooks |
| `wf/forgejo.sh` | up, down, status, reset, api, git (adapted from agentForge `dev-forge.sh`) |
| `wf/bootstrap.sh` | idempotent provisioning from `wf.yml` |
| `wf/mount.sh` | gives an existing git project the workflow: `wf/mount.sh PROJECT_DIR OWNER/REPO`; the whole template is copied in, the pipeline scripts included |
| `template/` | what `mount.sh` copies into a project: the agents (`.claude/agents/`), the CI file, a `CLAUDE.md` skeleton, and the pipeline in `.claude/hooks/`: `agent-done.sh` (SubagentStop hook: commits the developer's files, jailed ci-fast, push, PR, CI, review packet; posts the reviewer's verdict), `forge` (fixed verbs per role, called by the hook only), `jail.sh` (bubblewrap), `lib.sh`, `paths.py`; `mount.sh` adds `wf.json`, `settings.json` and `CODEOWNERS` |
| `wf/zone-probe.sh` | live check of the agent zone through a developer subagent (prepare, then verify its transcript) |
| `wf/land.sh` | operator tool: lands class C files (CI, ownership, Makefile, `.claude/`) through a PR and a force-merge |
| `wf/seed-tasks.sh`, `wf/tasks/` | six benchmark tasks as issues of `sample-tasks` |
| `wf/receiver.py` | webhook stub (Discord-shaped payloads), log in `~/.local/state/wf/run/receiver/receiver.jsonl` |
| `wf/phase2-check.sh` | phase 2 checks and the baseline: `hook`, `jail`, `agents`, `red`, `e2e`, `bench` (`docs/phase2.md`) |
| `wf/env-check.sh` | verification table; scenarios run on scratch repos, never on `sample-app` |
| `sample-app/` | the sample project (`make ci`, `make ci-fast`), a plain project: bootstrap and `land.sh` push it with the template mounted |
| `tasks-repo/` | initial content of `operator/sample-tasks` (README, issue template) |
| `docs/findings.md` | results of the "to be tested" list and the gaps found |
| `docs/phase2.md` | phase 2: what was built, every test, results and numbers |

## Identities

`wf-admin` (scripts only) · `operator` (human proxy, owns both repos, class C approver, force-merge) ·
`bot-dev` (branches, PRs, task labels) · `bot-review` (PR reviews, no tasks repo) · `bot-merge` (merges, system only).

## Risk routing

`wf.yml` `risk:` maps path globs to a class; `wf/cfg.py codeowners` renders `sample-app/CODEOWNERS` from it
(Forgejo reads CODEOWNERS lines as Go regexes). A = docs/tests, no review. B = `src/**`, bot-review must review.
C = CI, `.claude/**`, CODEOWNERS, Makefile, scripts, `.gitignore`: changed by the operator or the human only (never by an agent). They
are protected files: only operator's force-merge gets them in, and the pipeline's `forge dev push` refuses an agent branch touching them.
See `docs/findings.md` for what is and is not enforced by Forgejo itself.
