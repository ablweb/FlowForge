# Components

What exists and what it does. Terms are in [GLOSSARY.md](GLOSSARY.md), rules in [RULES.md](RULES.md).

```
operator ─▶ main session ─▶ developer subagent        (own worktree, file tools on the agent classes' paths only)
                               │ finishes
                               ▼
                    pipeline hook (agent-done.sh) ──▶ forge tool ──▶ Forgejo ──▶ CI runner (job container)
                               ▲                                        │
pipeline hook ─▶ review-run.sh ─▶ reviewer (independent session) ─ verdict ┘  merges after approval + green CI
                               (reads the review packet the hook wrote; or the operator starts it as a subagent: start: operator)
```

## 1. The lab's stack (`wf/forgejo.sh up`, rootless podman; in no package: a user brings their own Forgejo)

| Part | What it does |
|---|---|
| Forgejo (`forge-wf-forgejo`, :3100) | repositories, PRs, reviews, protection, CI trigger, API, webhooks |
| Actions runner (`forge-wf-runner`) | runs a PR's CI file in a fresh job container |
| Job image (`localhost/wf-tools:dev`, from `Containerfile.wf-tools`) | Python 3.11, git, make, jq, coverage |
| Mailpit (UI :8025, SMTP :1025), webhook receiver (`wf/receiver.py`) | only with `notify: true`: catch the forge's mails and the hook's emails, log the webhook posts and the hook's webhook notifications (Discord-shaped) |
| `operator/sample-app` | the sample project (`wordtools`): protected `main`, squash only, review requests from `CODEOWNERS` |
| `operator/sample-tasks` | private; its issues are the tasks (labels `risk:`, `status:`); only `operator` and `bot-dev` see it |
| Accounts (`host-forgejo.yml`) | `wf-admin` (scripts), `operator` (human proxy, owner, force-merge), `bot-dev`, `bot-review`, `bot-merge` |

## 2. Tooling (`wf/`)

| Group | File | Role |
|---|---|---|
| Config | `wf.yml` | the defaults a project starts from (risk classes, agent classes and roles, policy, CI) and the task labels: the core's, whatever the host |
| | `host-forgejo.yml` | the Forgejo host's ports, images, accounts and scopes, the forge rules of the two repositories and the sample (layer `host-forgejo`; `cfg.py` merges it into `wf.yml`) |
| | `cfg.py` | reads `wf.yml`, `host-forgejo.yml` and a project's `.claude/wf.json`; writes the first `wf.json`; renders `settings.json`, `CODEOWNERS`, the CI file (one job per CI component) and the protected-file patterns; finds the language pack of a folder and the readers of a project; checks rules |
| | `packs/<name>/` | a language pack (node, go, rust, python): `detect.py` (marker files, job image, test commands) and `reader.py` (what the architecture model reads); the only place that names a language |
| | `lib.sh` | helpers of the stack scripts, on top of the template's `lib.sh` |
| Stack | `forgejo.sh` | `up` (job image, stack and accounts when missing; the user makes the repositories), `down`, `status`, `reset`, `gc`; `api` and `git` helpers |
| | `bootstrap.sh`, `seed-tasks.sh`, `tasks/` | accounts, tokens, repositories, protection, labels, webhooks from `lab.yml` and `host-forgejo.yml` (idempotent; the rules are `forgejo-rules.sh`); the six benchmark tasks |
| | `mount.sh` | (`--host forgejo|github`; the package decides what, a checkout is `full`, `WF_PACKAGE` overrides it for the checks) gives a git project the workflow, files only: the template, a first `wf.json` (its CI from the flags, else from toolchain detection, per CI component when only the folders below the root have a toolchain, else from the defaults), the CI file, the readers of the project's languages, `settings.json`, `CODEOWNERS`; nothing is overwritten |
| | `layers.json` | what each layer holds and which layers a package has (read by `mount.sh` and `repair.sh`; the packages are built from it) |
| Operator tools | `install.sh` | the one entry of a package, copied to its root: the project is on the forge with a `main` already; checks the tools, runs `mount.sh --host H` (installs what the package holds without overwriting), then `setup.sh` or `github-setup.sh`; adds, commits and pushes nothing; prints the `land.sh` command for the mounted files; safe to rerun |
| | `package.sh` | builds the three packages as reproducible tarballs with a `SHA256SUMS` from `layers.json` (`--version`, `--out`) |
| | `release.sh` | publishes the packages as a GitHub release `v<VERSION>` of a repository of the operator's account (makes it public when missing, pushes HEAD to `main`, attaches the three archives and `SHA256SUMS`; `--dry` builds and reads only) |
| | `setup.sh` | the Forgejo side of a mounted project, on any Forgejo (the address is `forge.base`, from `origin` at mount): the tokens (`ACCOUNT.hdr`) and the user's two repositories are checked, then, as the operator, the settings, collaborators, labels and the protection of `main` from the project's class C (`forgejo-rules.sh`), `origin`; no webhooks; refuses an app without `main` (a protected `main` refuses a first push, measured 2026-12-07); pushes nothing |
| | `github-setup.sh` | the GitHub counterpart of `setup.sh` for a project mounted with `--host github`: the two repositories must exist (empty is fine); sets squash only with auto-merge, the ruleset (code owner review; `ci` and `wf/review` required, each pinned to its App; the operator on the bypass list), the labels, and pushes the history when the repository is empty |
| | `apply.sh` | changes a project's rules (a `jq` filter on `wf.json`): checks, renders, lands (`land.sh`), updates the forge's protected files |
| | `repair.sh` | replaces, by default and in the project's checkout, the wf files of the package that are missing or differ and renders `settings.json` and `CODEOWNERS` again; lands nothing, starts no pipeline (`--check` lists only) |
| | `task.sh` | `new` (needs a `--target`; the risk label follows from it; a class B task gets its review labels from the operator policy, with `--review`, `--no-review`, `--high-risk`; prints the developer's prompt), `prompt N`, `list` |
| | `status.sh` | read-only, one screen: the stack, the roles, the operator policy, the pipeline's last word per task (`--wait N` waits for the hook to end and prints it), open tasks, open PRs with CI and reviews, the worktrees, the pipeline's pending state |
| | `notify.sh` | the notification channels of the machine: `discord URL`, `email TO [--smtp URL --from ADDR --user USER]`, `show`, `test`, `off`; stored in the state folder, read by the hook for each message |
| | `waive.sh` | an exception: the operator drops a PR's pending review request, then wakes the pipeline: updates a branch that fell behind, merges now if CI is green, else schedules the merge again |
| | `approve.sh` | the operator's own review: an approval as `operator`, which releases its review request (`review:operator`); the forge merges by the normal rules |
| | `land.sh` | lands class C files through a PR, green CI and a force-merge |
| Checks | `env-check.sh` | the stack and the forge rules (76 rows, about 4 minutes; `quick`: 16 rows, 8 s) |
| | `dsl-check.py` | a syntax check of a Structurizr DSL file for the checks (quotes and braces, unique identifiers, defined endpoints) |
| | `phase2-check.sh` | the hook, the jail, mount, apply, setup, task, status, the review requests, the notification, the independent reviewer, the packages (95 rows, about 13 minutes); `github` is live and apart (16 rows and timing rows, 20 to 40 minutes by the connection; `data/github-check-last.txt`) |
| | `zone-probe.sh`, `bench.sh` | live checks through the app: `zone-probe.sh prepare|verify CHECKOUT [shell]` (the agent zone; with `shell` the probes of a shell role) and the benchmark |

`Makefile` (root): `image`, `up`, `down`, `bootstrap`, `seed`, `env-check`, `check` (quick), `regress` (both checks, about 18 minutes), `gc`. Never run two check groups at once: they share the scratch repositories.

## 3. The template (`template/`, mounted on a project)

`sample-app/` is a plain project; bootstrap and `land.sh` mount the template on it when they push it.

| File in the project | Role |
|---|---|
| `.claude/agents/developer.md`, `tester.md`, `reviewer.md` | the roles: style, judgement, `tools:` (developer and tester: Read, Edit, Write, Glob, Grep; reviewer: Read, Glob, Grep) |
| `.claude/skills/wf-operator/SKILL.md` | the operator's instructions: prompt formats, routing, the pipeline's word after a hand-back, the tools. Agents do not load skills |
| `.claude/settings.json` | generated from `wf.json`: the allow-list and deny rules, `autoMemoryEnabled: false`, the hooks below; no sandbox |
| `.claude/hooks/agent-done.sh` | `SubagentStop`, timeout 360 s: the pipeline (rules 12 to 16, 19 to 21) |
| `.claude/hooks/agent-bash.sh` | `PreToolUse` on Bash, in the project's settings only when a role is a shell role: nothing for the main session; for a subagent it allows only a shell role in an agent worktree and rewrites the command to run in `jail.sh`; every other call is denied (no `Bash` allow rule exists, so a missing or skipped hook leaves the agent no shell) |
| `.claude/agents/pt-developer.md` | the developer with the ponytail rules (MIT, licence in `pt-developer.LICENSE`); in the `ponytail` layer (`wf-full` only); not a role until `apply.sh '.agents.roles["pt-developer"] = "implement"'`; then the operator starts it instead of the developer |
| `.claude/agents/developer-shell.md` | the developer with a shell to run the tests; not a role until `apply.sh '.agents.roles["developer-shell"] = {stage: "implement", shell: true}'` |
| `.claude/hooks/agent-start.sh` | `SubagentStart` (matcher: the roles): the environment context, by stage, tools read from the agent's own file |
| `.claude/hooks/review-run.sh` | the independent reviewer: `start N` (from the pipeline hook) runs `run N` in the background: a headless session with the review role, whose final message goes to the review stage of `agent-done.sh` |
| `.claude/hooks/before-agent.sh` | `PreToolUse` on Agent, timeout 60 s: the forge's `main` into the checkout before a worktree is cut |
| `.claude/hooks/forge` | the forge tool: fixed verbs per role (`dev`, `review`, `operator`). It keeps the git verbs (`sync`, `push`, `fetch-main`) and hands every other verb to the host file. Called by the hook and the operator's scripts (`approve.sh`, `waive.sh`, `land.sh`, `task.sh`, `status.sh`, `apply.sh`) |
| `.claude/hooks/host-forgejo.sh` | the host file of a Forgejo forge: `h_<role>_<verb>` for `pr-open`, `automerge`, `update-branch`, `review-request`, `approve`, `ci-log`, `task-*`, … The operator's verbs answer in one JSON shape on every host (`pr-json`, `pr-list`, `reviews`, `task-list`, `ci-state`) |
| `.claude/hooks/host-github.sh` | the host file of github.com: the same verbs and JSON answers. The Apps' installation tokens (kept until two minutes before they end), the check `wf/review` (`rv_*`: one run per commit, carried to a new head), auto-merge by GraphQL, update-branch (waits for the new head), CI state and log from check runs. A connection that fails is tried again (a GET always, another method only when the connection was never made); a rate limit answer is waited out |
| `.claude/hooks/jail.sh` | bubblewrap around the quick check, the formatter and the architecture model |
| `.claude/hooks/model.py` | `ci.model` by default: the architecture model of the code (`docs/architecture.generated.dsl`), deterministic, from the class B files, in the languages of its readers |
| `.claude/hooks/readers/` | the readers `mount.sh` copied from the language packs, one per language of the project |
| `.claude/hooks/lib.sh`, `paths.py` | token handling, API and git helpers, `notify` (sends the hook's word to the webhook and the email of the state folder); the risk class of a path |
| `.claude/wf.json` | the project's rules (class C, changed by `apply.sh`): forge host (`forge.host`) and address, repositories, CI (`image`, `full`, `fast`, `format`), risk classes with their `approver`, `policy` (`follow`, `review`), `agents.classes`, `agents.roles`. No secret, no machine path |
| `CLAUDE.md`, `CODEOWNERS`, `.forgejo/workflows/ci.yml` | the project's facts (a skeleton; nothing tooling enforces, no access rules); generated from the risk classes; the CI file (rendered once at mount, checks out with `git` and the job token, no action download) |
| `Makefile`, `src/`, `tests/`, `docs/` | the project itself; `sample-app/` offers `make ci` and `make ci-fast` |

## 4. Claude Code settings tied to agents

| Where | Setting | Value |
|---|---|---|
| Agent file | `tools` | per role, see above; no Bash |
| | `model`, `permissionMode` | `inherit`; `dontAsk` (anything not allowed is refused; ignored under an auto parent: rule 3) |
| | `isolation` | developer and tester: `worktree`; reviewer: none |
| `settings.json` | `permissions.allow` | Read and Edit of the agent classes' globs in the checkout and `.claude/worktrees/*/`; Read of their folders (Glob and Grep check them) and of `.claude/wf/review/**` |
| | `permissions.deny` | Read and Edit of every class C path and of `.git`, in the checkout and the worktrees |
| Not used | | agent-file fields `maxTurns`, `skills`, `memory`, `background`, `omitClaudeMd`, `hooks`, `initialPrompt`; settings `agent`, `claudeMdExcludes` |

## 5. Data and state

| Path | Content |
|---|---|
| `docs/` | the user's documentation (a package carries `README.md` and `docs/usage.md` only): `usage.md`, `benchmark.md`, and `data/` with `benchmarks.xml` (prices) and the benchmark runs' tables (`bench.sh collect` writes `bench-last.txt`) |
| `dev/` | this folder: the references for working on the project; `data/` the last result table of each check, `architecture.dsl` the hand-written Structurizr model of the current state |
| `~/.local/state/wf/run/` (`WF_STATE` moves it) | access tokens (mode 700), the runner's data, the receiver log, the podman socket, the notification channels (`notify-url`, `notify-mail`), the hook's state (strikes, packet heads, the notes of the tasks) |
| `.wf/` (not in git) | check outputs, `runs/`, `archive-*` of superseded attempts; no secret |
