# Components

What exists, where it is and what it does. Terms are in [GLOSSARY.md](GLOSSARY.md); rules are in [RULES.md](RULES.md).

## How they fit

```
operator ─▶ main session ─▶ developer subagent        (own worktree, file tools on src/tests/docs only, no shell, no git)
                               │ finishes
                               ▼
                    pipeline hook (agent-done.sh) ──▶ forge tool ──▶ Forgejo ──▶ CI runner (job container)
                               ▲                                        │
operator ─▶ main session ─▶ reviewer subagent ─ verdict ───────────────┘  merges after approval + green CI
                               (reads the review packet the hook wrote)
```

## 1. The stack (local services, rootless podman)

| Component | What it does |
|---|---|
| **Forgejo server** (`forge-wf-forgejo`, port 3100) | The forge: repositories, PRs, reviews, branch protection, CI trigger, API, webhooks. |
| **Actions runner** (`forge-wf-runner`) | Runs the CI file of a PR in a fresh job container. |
| **Job image** (`localhost/wf-tools:dev`, from `Containerfile.wf-tools`) | The container CI runs `make ci` in: Python 3.11, git, make, jq, coverage. |
| **Mailpit** (`forge-wf-mailpit`, port 8025) | Catches the notification mails (review requests, failed runs). Runs with `notify: true` in `wf.yml`, like the receiver and the webhooks. |
| **Webhook receiver** (`forge-wf-receiver`, `wf/receiver.py`) | Stand-in for Discord: accepts the forge's webhook posts and logs them. |

## 2. Repositories and accounts

| Component | What it is |
|---|---|
| **`operator/sample-app`** | The sample project (a small word-counting library, `wordtools`). Protected `main`, squash only, review requests from `CODEOWNERS`. |
| **`operator/sample-tasks`** | Private repository whose issues are the tasks, with `risk:` and `status:` labels. Only `operator` and `bot-dev` can see it. |
| **Accounts** | `wf-admin` (scripts), `operator` (human proxy, owner, force-merge), `bot-dev`, `bot-review`, `bot-merge`. Defined in `wf/wf.yml`. |

## 3. Workflow tooling (`wf/`)

| File | Role |
|---|---|
| `wf.yml` | The package configuration: ports, images, accounts and scopes; the defaults a project starts from (risk classes, agent classes, CI); the forge rules of a project's two repositories (profiles `app` and `tasks`: settings, protection, labels, webhooks); the sample project. |
| `cfg.py` | Reads `wf.yml` and a project's `.claude/wf.json`; writes a project's first `wf.json`, renders its `.claude/settings.json`, `CODEOWNERS` and protected-file patterns, checks its rules. Classifies paths with the template's `paths.py`. |
| `lib.sh` | The stack scripts' helpers, on top of the template's `.claude/hooks/lib.sh`. |
| `forgejo.sh` | `up`, `down`, `status`, `reset` of the stack; `api` and `git` helpers. |
| `bootstrap.sh` | Creates accounts, tokens, repositories, protection, labels, webhooks and the first commit from `wf.yml`; safe to rerun. |
| `seed-tasks.sh`, `tasks/` | Load the six benchmark tasks as issues. |
| `mount.sh` | Gives an existing git project the workflow, files only: copies the template in (agents, pipeline scripts, a `CLAUDE.md` skeleton; nothing is overwritten), writes the project's `.claude/wf.json` (repositories, CI image and commands from `--image`, `--ci`, `--fast`, risk and agent classes), renders the CI file once, `settings.json` and `CODEOWNERS`. |
| `setup.sh` | Puts a mounted, committed project on the forge: its app repository (profile `app`, its history on main, protection from its own class C) and its tasks repository (profile `tasks`). Safe to rerun. |
| `apply.sh` | Changes a project's rules: a `jq` filter on `.claude/wf.json`, checked, then `settings.json` and `CODEOWNERS` rendered, landed (`land.sh`), the forge's protected files updated, the checkout pulled. `--local` renders only; `--file PATH` lands more files with them. |
| `status.sh` | One screen of what is going on: the stack's containers, then for a mounted project its roles, open tasks by labels, open pull requests with CI and review state, the last merged, the agents' worktrees (branch, last commit, uncommitted files) and the pipeline's pending state (review packets whose PR is still open, recent strikes and nudges). Read-only, no secret printed. |
| `approve.sh` | Operator tool: accepts a pull request without a reviewer agent: an approval as `operator`, then the operator's own merge once CI is green (it overrides the pending review request). The operator's judgement, not a review. |
| `task.sh` | The operator's task tool for a mounted project: `new` needs at least one `--target` (a file or folder of the project), derives the `risk:` label from the targets, creates an issue of its tasks repository with the `status:todo` label and prints the developer's prompt (`Task #N: <title>. <body>`), `prompt N` and `list` read them back. |
| `upgrade.sh` | Brings the template files of a mounted project up to date (`mount.sh` keeps what exists): reports the agents and pipeline scripts that differ from `template/`, `--apply` replaces them and lands them through `apply.sh --file`. `CLAUDE.md`, the CI file and `wf.json` are the project's own and stay. |
| `zone-probe.sh` | Live check of the agent zone: `prepare` puts canaries outside the zone and prints the probe prompt for a developer subagent; `verify` reads its transcript and the filesystem. |
| `land.sh` | Operator tool: puts class C files of a project (`-C DIR`; default: `sample-app` with the template mounted) on its main through a PR, green CI and a force-merge. |
| `env-check.sh` | Regression of the stack and the forge rules. |
| `phase2-check.sh` | Checks without a model: `hook`, `hookpar`, `jail`, `mount`, `project`. |
| `bench.sh` | The benchmark through the app: `prepare` recreates the sample and prints the operator prompt for a session in default mode; `collect` reads that session's subagent transcripts and the forge (per task and per agent role; the operator is not measured; prices from `benchmarks.xml`). |

Entry points in the root `Makefile`: `image`, `up`, `down`, `bootstrap`, `seed`, `env-check`, `check` (quick), `regress` (everything), `gc` (`forgejo.sh gc`: job containers that never ran, hook state of old tasks).

## 4. The template (`template/`, mounted on a project)

`template/` holds only what every project gets; `mount.sh` copies it in and generates the rest. `sample-app/` is a plain project:
bootstrap and `land.sh` mount the template on it when they push it, so the forge's `operator/sample-app` holds both.

| File (in the mounted project) | Role |
|---|---|
| `.claude/agents/developer.md` | The developer: file tools, own worktree, steps for one task. No word about what it may access. |
| `.claude/agents/tester.md` | The tester: the same file tools, own worktree, writes the missing tests only (class A); optional and rarely used. |
| `.claude/agents/reviewer.md` | The reviewer: read-only file tools, the review packet, the verdict format. |
| `.claude/settings.json` | Generated from `.claude/wf.json` (`mount.sh`, `apply.sh`). The agent zone (allow-list and the deny rules for class C and `.git`) and the `SubagentStop` hook. No sandbox. |
| `.claude/skills/wf-operator/SKILL.md` | The operator's instructions: prompt formats, routing by class, what to do on each `[pipeline]` message, the request-changes loop, the tools (`land`, `apply`, `upgrade`, `task`). Operator-only: agents do not load skills, and `.claude/**` is denied to them. |
| `.claude/hooks/agent-done.sh` | The pipeline hook (see [GLOSSARY](GLOSSARY.md)): runs when a subagent finishes. Commits the developer's changes, runs the pipeline, writes the review packet, posts the reviewer's verdict. |
| `.claude/hooks/wf-tools.py` | Optional, off by default: the `wf` MCP server (stdio, standard library) with the hand-in tools `commit_message` and `verdict`. Checks the form and answers; keeps no state. A project enables it by listing a tool in an agent's `tools:`, an inline `mcpServers: wf` entry and an `mcp__wf__*` allow rule; the hook then reads the call from the agent's transcript. Not proven in a live session. |
| `.claude/hooks/agent-start.sh` | `SubagentStart` hook (matcher: the roles of `.claude/wf.json`): gives the agent, by the stage its role serves, its environment as context before its first prompt: its tools (read from its own agent file), what the pipeline does after it, and, for the developer, that the task names its target files. Names no folder. |
| `.claude/hooks/before-agent.sh` | `PreToolUse` hook on the Agent tool of the operator's session: `forge dev fetch-main` puts the forge's `main` into the checkout before a worktree is cut. |
| `.claude/hooks/forge` | The forge tool: a fixed list of verbs (`sync`, `push`, `pr-open`, `automerge`, `pr-behind`, `update-branch`, `approve`, `request-changes`, `ci-wait`, `ci-log` …). Called by the hook only, never by an agent. |
| `.claude/hooks/jail.sh` | Runs a command in a bubblewrap jail: read-only filesystem, writable worktree, no network, no home folder, the state folder hidden wherever it is. |
| `.claude/hooks/lib.sh`, `paths.py` | Token handling, API and git helpers; the risk class of a path. |
| `.claude/wf.json` | The project's workflow rules, written once by `mount.sh` and then the project's own (class C; changed with `apply.sh`): forge address, its repositories, its CI (image, full check, quick check, optional formatter), its risk classes and agent classes. No secret, no machine path. |
| `CLAUDE.md` | The project's own (kept when it exists; the template's is a skeleton to fill in): project facts every session loads: language and where the code and tests live. Nothing that tooling enforces (lint, coverage): a failure comes back from the pipeline. No access rules. |
| `CODEOWNERS` | Generated from the risk classes of `.claude/wf.json`; makes the forge request the right review. |
| `.forgejo/workflows/ci.yml` (written once) | Rendered at mount from the template with the project's job image and full check; the project's own afterwards. It checks out from the forge with `git` and the job's token (no action download, no internet, no `node` in the image). |
| `Makefile` | The project's own; `sample-app/` offers `make ci` and `make ci-fast` (with `scripts/lint.py`), the defaults of `ci.full` and `ci.fast`; its `scripts/format.py` is the default `ci.format`. |
| `src/`, `tests/`, `docs/`, `README.md` | The project itself (`sample-app/`: `wordtools`; `tests/slow/` runs only in CI). |

## 5. Agents and the Claude Code features they use

| Component | Detail |
|---|---|
| **Main session** | The operator's Claude Code session; started from the app. Starts subagents with the Agent tool. |
| **Developer, reviewer** | Subagents with file tools only; the developer has its own worktree (`isolation: worktree`), the reviewer only reads. They compute, nothing else. |
| **Agent zone** | The permission allow-list in `.claude/settings.json`: Read and Edit only on the agent classes' paths. |
| **Hook** | `SubagentStop` runs the pipeline hook on the host. |

### Claude Code settings tied to agents

| Where | Setting | Value here |
|---|---|---|
| Agent file (`.claude/agents/*.md`) | `name`, `description` | `developer`, `reviewer` |
| | `tools` | developer: Read, Edit, Write, Glob, Grep. Reviewer: Read, Glob, Grep. No Bash |
| | `model` | `inherit`: the model of whoever started the session (benchmarks: `sonnet`) |
| | `permissionMode` | `dontAsk`: anything not pre-approved is refused, no prompt (ignored under an auto parent, observed; accept-edits and bypass parents not tested): the operator runs in default mode |
| | `isolation` | developer: `worktree`, own worktree under `.claude/worktrees/`; reviewer: none (it writes nothing) |
| Project settings (`.claude/settings.json`, generated) | `autoMemoryEnabled` | `false` |
| | `permissions.allow` | `Read` and `Edit` of the agent classes' globs (`src/**`, `tests/**`, `docs/**`, `*.md`), each in the checkout and in `.claude/worktrees/*/`; `Read` of those folders themselves (Glob and Grep check them) and of `.claude/wf/review/**`. Nothing else: an agent (`dontAsk`) is refused the rest, the operator is asked |
| | `permissions.deny` | `Read` and `Edit` of every class C path and of `.git`, in the checkout and in `.claude/worktrees/*/` (inside the project reads are allowed by default, so infrastructure is closed by name) |
| | `hooks.SubagentStart` (matcher: the roles) | `$CLAUDE_PROJECT_DIR/.claude/hooks/agent-start.sh`, timeout 10 s |
| | `hooks.PreToolUse` (matcher `Agent`) | `$CLAUDE_PROJECT_DIR/.claude/hooks/before-agent.sh`, timeout 60 s |
| | `hooks.SubagentStop` | `$CLAUDE_PROJECT_DIR/.claude/hooks/agent-done.sh`, timeout 360 s (it ends by itself within 240 s); a missing hook prints a message to the operator |
| Session used by the benchmark | a session opened in the bench checkout from the app, default permission mode, model `claude-sonnet-5-5` | the operator's own; the agents inherit its model |
| Available, not used | agent-file fields `maxTurns`, `skills`, `mcpServers`, `memory`, `background`, `omitClaudeMd`, `hooks`, `autoCompactWindow`, `initialPrompt`; settings `agent`, `claudeMdExcludes` | |

## 6. Data and local state

| Path | Content |
|---|---|
| `docs/data/benchmarks.xml` | Both benchmark tests (T1, T2) with per-agent numbers. |
| `docs/data/*.txt` | Raw result tables of the checks and the benchmark. |
| `docs/architecture.dsl` | Hand-written Structurizr model of the current state. |
| `~/.local/state/wf/run/` (per user, outside every project; `WF_STATE` moves it) | Access tokens (mode 700), the runner's data, the receiver log, the podman socket, the hook's state (strikes, packet heads). |
| `.wf/` (not in git) | Check outputs, `runs/`, `archive-*` of the superseded attempts. No secret. |
