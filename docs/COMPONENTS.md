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
| **Mailpit** (`forge-wf-mailpit`, port 8025) | Catches the notification mails (review requests, failed runs). |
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
| `wf.yml` | The single configuration: ports, images, accounts and scopes, risk classes (path globs), repository settings and protection, labels, webhooks, the agent classes (the paths agents may read and write). |
| `cfg.py` | Reads `wf.yml`; renders `CODEOWNERS`, the protected-file patterns, the class of a path, and `sample-app/.claude/settings.json`. |
| `lib.sh` | Shared shell helpers; keeps access tokens out of command lines. |
| `forgejo.sh` | `up`, `down`, `status`, `reset` of the stack; `api` and `git` helpers. |
| `bootstrap.sh` | Creates accounts, tokens, repositories, protection, labels, webhooks and the first commit from `wf.yml`; safe to rerun. |
| `seed-tasks.sh`, `tasks/` | Load the six benchmark tasks as issues. |
| `forge` | The forge tool: a fixed list of verbs (`sync`, `push`, `pr-open`, `automerge`, `merge-now`, `pr-behind`, `update-branch`, `approve`, `request-changes`, `ci-wait`, `ci-log` …). Called by the pipeline hook only, never by an agent. |
| `hooks/agent-done.sh` | The pipeline hook (see [GLOSSARY](GLOSSARY.md)): runs when a subagent finishes. Commits the developer's changes, runs the pipeline, writes the review packet, posts the reviewer's verdict. Its state is in `.wf/run/hook`. |
| `hooks/jail.sh` | Runs a command in a bubblewrap jail: read-only filesystem, writable worktree, no network, no home folder. |
| `mount.sh` | Gives an existing git project the workflow: copies the template (agents, settings, `CODEOWNERS`, CI file, `CLAUDE.md`; nothing is overwritten) and writes `WF_HOME` and the forge repository names into the project's uncommitted `.claude/settings.local.json`. Files only: putting the project on the forge with the protection rules is not automated yet. |
| `land.sh` | Operator tool: puts class C files into `sample-app` through a PR and a force-merge. |
| `env-check.sh` | Regression of the stack and the forge rules. |
| `phase2-check.sh` | Checks of the agent zone and pipeline (`hook`, `jail`, `agents`, `red`, `e2e`) and the benchmark (`bench`). |

Entry points in the root `Makefile`: `image`, `up`, `down`, `bootstrap`, `seed`, `env-check`.

## 4. The template (`sample-app/`, mounted on a project)

| File | Role |
|---|---|
| `.claude/agents/developer.md` | The developer: file tools, own worktree, steps for one task. |
| `.claude/agents/reviewer.md` | The reviewer: read-only file tools, the review packet, the verdict format. |
| `.claude/settings.json` | Generated. The agent zone (permission allow-list), edit denials for class C, the sandbox for the operator's shell, and the `SubagentStop` hook. |
| `CLAUDE.md` | Project facts every session loads: language, test layout, lint rules (agents cannot read `scripts/` or `Makefile`). |
| `CODEOWNERS` | Generated from the risk classes; makes the forge request the right review. |
| `.forgejo/workflows/ci.yml` | The CI file: `make ci` in the job image. |
| `Makefile`, `scripts/lint.py` | `make ci` and `make ci-fast`. |
| `src/`, `tests/`, `docs/`, `README.md` | The sample project itself. `tests/slow/` runs only in CI. |

## 5. Agents and the Claude Code features they use

| Component | Detail |
|---|---|
| **Main session** | The operator's Claude Code session; started from the app. Starts subagents with the Agent tool. |
| **Developer, reviewer** | Subagents with file tools only; the developer has its own worktree (`isolation: worktree`), the reviewer only reads. They compute, nothing else. |
| **Agent zone** | The permission allow-list in `.claude/settings.json`: Read and Edit only on the agent classes' paths. |
| **Sandbox** | Claude Code's restriction on shell commands. Agents have no shell, so it only restricts the operator's own. |
| **Hook** | `SubagentStop` runs the pipeline hook on the host. |

### Claude Code settings tied to agents

| Where | Setting | Value here |
|---|---|---|
| Agent file (`.claude/agents/*.md`) | `name`, `description` | `developer`, `reviewer` |
| | `tools` | developer: Read, Edit, Write, Glob, Grep. Reviewer: Read, Glob, Grep. No Bash |
| | `model` | `inherit`: the model of whoever started the session (benchmarks: `sonnet`) |
| | `permissionMode` | `dontAsk`: anything not pre-approved is refused, no prompt |
| | `isolation` | developer: `worktree`, own worktree under `.claude/worktrees/`; reviewer: none (it writes nothing) |
| Project settings (`.claude/settings.json`, generated) | `autoMemoryEnabled` | `false` |
| | `sandbox.*` | the operator's shell only (agents have none): |
| | `sandbox.enabled`, `failIfUnavailable` | `true`: no sandbox, no run |
| | `sandbox.allowUnsandboxedCommands` | `false`: no escape from the sandbox |
| | `sandbox.autoAllowBashIfSandboxed` | `true` |
| | `sandbox.network.allowedDomains` | none: no network |
| | `sandbox.filesystem.denyRead` | `/`: everything is closed |
| | `sandbox.filesystem.allowRead` | `.` (the project) and the system runtime `/usr /bin /sbin /lib /lib64 /etc` |
| | `sandbox.filesystem.denyWrite` | class C paths of the main checkout |
| | `permissions.allow` | `Read` and `Edit` of the agent classes' globs (`src/**`, `tests/**`, `docs/**`, `*.md`), each in the checkout and in `.claude/worktrees/*/`; `Read` of those folders themselves (Glob and Grep check them) and of `.claude/wf/review/**`. Nothing else: an agent (`dontAsk`) is refused the rest, the operator is asked |
| | `permissions.deny` | `Edit` on class C paths; `Read` and `Edit` of `CLAUDE.md` (class C, matched by `*.md`) |
| | `hooks.SubagentStop` | `$WF_HOME/wf/hooks/agent-done.sh`, timeout 900 s; a missing `WF_HOME` prints a message to the operator |
| `.claude/settings.local.json` (not committed, written by `mount.sh`) | `env` | `WF_HOME` (this package), `FORGE_APP`, `FORGE_TASKS` |
| Session flags used by the benchmark | `-p`, `--model sonnet`, `--setting-sources project`, `--permission-mode acceptEdits`, `--disable-slash-commands`, `--strict-mcp-config`, `--max-budget-usd`, `--output-format stream-json` | one session per task started by the check script (the test driver); the workflow itself is used from the Claude Code app; the first test also used `--agent`, `--tools`, `--append-system-prompt`, `--settings <host file>` and `env -i` |
| Available, not used | agent-file fields `maxTurns`, `skills`, `mcpServers`, `memory`, `background`, `omitClaudeMd`, `hooks`, `autoCompactWindow`, `initialPrompt`; settings `agent`, `claudeMdExcludes` | |

## 6. Data and local state

| Path | Content |
|---|---|
| `docs/data/benchmarks.xml` | Both benchmark tests (T1, T2) with per-agent numbers. |
| `docs/data/*.txt` | Raw result tables of the checks and the benchmark. |
| `docs/architecture.dsl` | Hand-written Structurizr model of the current state. |
| `.wf/` (not in git) | `run/` access tokens and logs (mode 700), `runs/`, `archive-*` of the superseded attempts. |
