# workflow

A local Forgejo environment (and, since 2026-11, a GitHub host) for testing a CI/CD workflow template that is mounted on an existing project:
branch protection, risk routing by path, CI, notifications, and a private companion repo for tasks.
Phase 2 (native baseline) is built; its model-free checks pass (`wf/phase2-check.sh`: 94 rows, about 13 minutes; `wf/env-check.sh`: 76 rows, about 4 minutes; 2026-11-14): the operator's main Claude Code session hands tasks to developer and
reviewer subagents that have file tools only (no shell, no git) and may read and write only `src/`, `tests/`, `docs/` and
top-level `*.md`; when one finishes, a hook starts the pipeline (commit, push, PR, CI, merge after review). See `docs/phase2.md`. No dispatcher yet. The agentForge runtime that used to live here is now in
`../agentForge.old`.

## Read this first

| Document | What it gives |
|---|---|
| [docs/GLOSSARY.md](docs/GLOSSARY.md) | Every term, defined once |
| [docs/COMPONENTS.md](docs/COMPONENTS.md) | What exists and what each part does (the stack, `wf/`, the template) |
| [docs/RULES.md](docs/RULES.md) | The rules and what enforces each |
| [docs/packaging.md](docs/packaging.md) | The layers, the profiles (`ci`, `agents`) and the packages |
| [docs/phase2.md](docs/phase2.md) | The design record: flow, checks, why it is built this way, limits, the baseline |
| [docs/review.md](docs/review.md) | The benchmark runs and the live runs: what the agents cost, what the policies did |
| [docs/findings.md](docs/findings.md) | What the forge does and does not enforce |
| `docs/data/` | `benchmarks.xml` and the raw result tables |

## Install a package

`wf/package.sh` builds `dist/wf-ci-V.tar.gz`, `wf-agents-V.tar.gz`, `wf-full-V.tar.gz` and `SHA256SUMS` (see `docs/packaging.md`). Unpack one, then
`./install.sh PROJECT OWNER/APP --host github|forgejo [--profile ci|agents]` (the profile defaults to the richest the package holds).

## Run it

```
make image                 # build localhost/wf-tools:dev (job image)
make up                    # Forgejo :3100, runner; with notify: true (wf.yml) also Mailpit :8025 (SMTP :1025) and the webhook stub :3101
make bootstrap seed        # accounts, repos, protection, hooks (idempotent), then the 6 benchmark tasks
make env-check             # pass/fail table; `wf/env-check.sh quick` skips the PR scenarios (8 s)
make check | regress       # quick check (8 s) | env-check plus phase2-check all (about 18 minutes)
make gc                    # CI job containers that never ran, old hook state
wf/forgejo.sh down|reset   # reset deletes the volume and the state folder
```

The stack stops on reboot: `wf/forgejo.sh up`. Mailpit also needs `docker.io/axllent/mailpit` pulled once. The hook sends its word (merged, needs a review, stopped) to the channels of `~/.local/state/wf/run`: after `make up` the local receiver and Mailpit; `wf/notify.sh discord URL` and `wf/notify.sh email TO [--smtp URL --user USER]` set a real Discord webhook and a real mailbox (`show`, `test` and `off` too). Secrets (`~/.local/state/wf/run/<user>.env|hdr`, mode 600,
outside every project) are never printed; `wf/forgejo.sh api [--as USER] METHOD PATH [JSON]` and `git [--as USER] ...` use them.

## On GitHub instead of Forgejo

`wf/mount.sh PROJECT OWNER/APP --host github` (the CI file goes to `.github/workflows`, CODEOWNERS names the repository's owner), then `wf/github-setup.sh PROJECT`. Add `--profile ci` for the CI and the risk classes alone: no agents, no Apps, no tasks repository, only the operator's token (see `docs/packaging.md`).
You create the two repositories (empty is fine; a public one, or a paid plan: a free private repository enforces no ruleset), two GitHub Apps (`wf-dev`: Contents,
Pull requests, Issues read and write, Actions and Checks read; `wf-review`: Pull requests and Checks write, Contents read), install both on both repositories, and a
fine-grained token of your account for both repositories (Administration, Contents, Pull requests, Issues, Workflows, Actions and Checks). The credentials go to
`~/.local/state/wf/run/github/` (`operator.token`, `dev.app` and `review.app` with `APP_ID` and `INST_ID`, `dev.pem`, `review.pem`). The operator's tools and the hook then work as on
Forgejo. The live check is `wf/phase2-check.sh github` (needs `github/check-repo`: owner/wf-spike…).

## Using the workflow (operator)

`wf/init.sh PROJECT_DIR [OWNER/APP] [mount options]` does all of this in one command: it checks the tools, builds the job image and brings up the stack and the accounts when they are missing, mounts, commits the mounted files (only them) and sets the project up. OWNER/APP defaults to `operator/<folder name>`; rerunning is safe. By hand: once per machine `make image up bootstrap` (the stack and the accounts), then, per project:

```
wf/mount.sh PROJECT_DIR operator/my-app [--image IMAGE --ci "npm test" --fast "npm run lint" --format 'npx prettier --write "$@"']   # files only, nothing overwritten
git -C PROJECT_DIR add -A && git -C PROJECT_DIR commit -m "chore: mount the workflow"
wf/setup.sh PROJECT_DIR      # the forge side: operator/my-app (its history on main) and operator/my-app-tasks, with the rules
```

`--image`, `--ci` and `--fast` default to the project's toolchain: a `make ci` target keeps `make ci` and `make ci-fast` and the default job image; otherwise the marker file of a language pack picks the job image and test commands (`packs/node`, `go`, `rust` and `python` ship; the first by name wins when a folder has two markers), and `mount.sh` says what it chose. The quick check runs in the jail without network, so it must pass in the checkout with no download; change it with `wf/apply.sh` otherwise.

`mount.sh` also writes `docs/architecture.generated.dsl`, a Structurizr C4 model of the code (the class B files: a container per top-level folder, a component per file, imports as relationships where the language's reader has them: python, javascript and typescript do), and the hook keeps it current: when a task changes class B files it regenerates the model after the rebase and amends it into the developer's commit. `--model COMMAND` replaces the generator, `--model ""` turns it off (`wf/apply.sh '.ci.model = "..."'` later). A project mounted earlier opts in with `wf/upgrade.sh PROJECT_DIR --apply` and `wf/apply.sh PROJECT_DIR '.ci.model = "python3 .claude/hooks/model.py"'`; its first class B task creates the model, so let that one merge before parallel class B tasks start (two tasks that both add the file conflict).

A project with no toolchain at its root but one in folders below it (`api/` and `web/`, each with its own marker file) gets one CI component per folder in `ci.components` of `.claude/wf.json`: its own image, full check and quick check, one CI job each, and the job `ci` (the status the forge requires) that runs always and passes only when every component passed. The hook runs the formatter and the quick check of the components a task touches, in their folders. A toolchain at the root wins over folders below it; change a project's components with `wf/apply.sh`, and land the CI file again with `wf/land.sh` (it is written once).

The core of wf names no language. The markers, job images, test commands and the architecture model's readers of node, go, rust and python are language packs in `packs/` (`detect.py` and `reader.py` each); `mount.sh` copies the readers of the languages a project has files in to `.claude/hooks/readers/`, and with no pack installed it falls back to the defaults of `wf/wf.yml` and the model writes nothing. `WF_PACKS` points `mount.sh` at another folder of packs.

- Open the project in the Claude Code app and hand tasks to the agents: `Task #N: <title>. <body>` to the developer,
  `Review task #N.` to the reviewer (the pipeline starts the reviewer itself; a role with `start: operator` leaves it to you). The tasks are issues of the tasks repository: `wf/task.sh PROJECT_DIR new TITLE --target PATH... [--body TEXT]`
  creates one (at least one target, a file or folder that exists; the risk class follows from the targets) and prints the developer's prompt;
  `prompt N` and `list` read them. The operator's instructions travel with the project in `.claude/skills/wf-operator`.
- `wf/status.sh PROJECT_DIR` shows what is going on: tasks, open PRs with CI and reviews, the agents' worktrees, the pipeline's pending state.
- The project's rules live in `.claude/wf.json`: its repositories, its CI (job image, `ci.full`, `ci.fast`, `ci.format`, `ci.model`), its risk classes and
  the agent classes. Change them with `wf/apply.sh PROJECT_DIR 'JQ-FILTER'`, for example `'.risk.B.paths += ["lib/**"]'` (agents
  may then change `lib/`, reviewed) or `'.risk.C.paths += ["Dockerfile"]'` (infrastructure: agents denied, operator only). It
  checks the change, renders `settings.json` and `CODEOWNERS`, lands them and updates the forge's protection. You can ask your
  operator session to run it; you approve the command.
- Review is the operator's policy (`policy.follow`, `policy.review` in `.claude/wf.json`; `wf/status.sh` shows it, `wf/apply.sh` changes it): `wf/task.sh` marks a class B task for the reviewer agent and/or for the operator's own review when it creates the task, and the pipeline asks the forge for exactly those reviews ([rule 10](docs/RULES.md)). Default: every class B task is reviewed by the reviewer agent. A task without a mark merges when CI is green. `wf/approve.sh PROJECT_DIR N` is the operator's own approval; `wf/waive.sh PROJECT_DIR N` drops the reviewer's request in an exception.
  A project mounted earlier keeps its class B `approver` and has no `policy` (the defaults apply); `wf/apply.sh PROJECT_DIR '.risk.B.approver = null'` moves it to the labels.
- When this repository's template changes (a hook fix, an agent edit), a mounted project does not follow by itself: `wf/upgrade.sh PROJECT_DIR`
  lists what differs, `wf/upgrade.sh PROJECT_DIR --apply` replaces it and lands it (class C, like `apply.sh`).
- **Run your session in default permission mode, never auto.** Subagents inherit an auto session's mode, which overrides their
  `permissionMode: dontAsk`, and the agents' restriction (read and write only `src/`, `tests/`, `docs/`, top-level `*.md`) then
  does not apply: in a live probe an agent of an auto session read the token folder and wrote into the home folder. Accept-edits
  and bypass modes are not tested; do not use them either.
- Inside the project Claude Code allows reads unless a rule denies them, so `settings.json` denies infrastructure by name (class C
  paths and `.git`). Those denies also apply to your own session's Read tool; read such files from your shell.
