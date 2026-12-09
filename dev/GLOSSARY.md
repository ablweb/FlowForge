# Glossary

Every term the project uses, defined once. The docs of `dev/` use only these terms; a new term is added here first. The user's docs (`README.md`, `docs/`) are short and plain. Names in `code font` are files, commands or fields. See [COMPONENTS.md](COMPONENTS.md) for the parts and [RULES.md](RULES.md) for the rules.

## Naming

| Term | Meaning |
|---|---|
| **FlowForge / wf** | The project's name; `wf` is its short form ("workflow"), used for its containers (`forge-wf-*`) and its folder `wf/`. |
| **workflow** | The whole chain from a task to a merged change: task, agent, pipeline, review, merge. |
| **mount / `mount.sh`** | Giving an existing project the workflow: the whole template is copied in, the pipeline scripts included (`.claude/hooks/`). |
| **state folder** | `~/.local/state/wf/run` (`WF_STATE` moves it): the access tokens and the stack's and hook's runtime state, per user and outside every project. |
| **template** | The files and settings that give an existing project the workflow: `template/` (the agents and pipeline scripts under `.claude/`, the CI file, a `CLAUDE.md` skeleton); `mount.sh` adds the generated `settings.json`, `wf.json` and `CODEOWNERS`. |
| **stack** | The local services the workflow runs on: Forgejo and its runner; with `notify: true` also Mailpit (mail catcher and SMTP server) and the webhook receiver. |
| **T1 / T2** | The two benchmark tests of the agents. T1 = scripted launcher (first attempt, superseded): one session per agent, started by a script. T2 = native baseline (current): subagents. In both the operator is this session and is not measured. Data: `docs/data/benchmarks.xml`. |

## People and roles

| Term | Meaning |
|---|---|
| **operator** | Whoever runs the main session and owns the repositories: the user in the Claude Code app, or a main session acting for them (in the benchmarks, the desktop session that ran them). Also the forge account `operator`. The only one who changes class C files. |
| **agent** | A Claude model instance doing one job with limited tools: the developer or the reviewer. |
| **subagent** | An agent started by the main session with Claude Code's Agent tool, with its own context and tools. |
| **main session** | The Claude Code session the operator talks to. It hands tasks to subagents. |
| **role** | An agent file `.claude/agents/<name>.md` (style, judgement, `tools:`) with its entry in `agents.roles` of `.claude/wf.json`. Roles are the project's; stages are wf's. |
| **shell role** | A role marked `shell: true` in `agents.roles` (it serves implement; its file lists `Bash`, e.g. `developer-shell`). Its subagent has a shell only through `.claude/hooks/agent-bash.sh`, which runs each command in the jail: the worktree writable, nothing outside it, no network, no home, no state folder. A project opts in with `apply.sh`. |
| **stage** | What the pipeline does with the output of an agent: `implement` (ships the files it changed: commit, check, PR, CI), `review` (posts its verdict on the PR), `report` (ships nothing; its final message is for the operator). The map from role to stage is `agents.roles`; a role may narrow its zone with `classes`. |
| **developer** | Subagent that implements one task on a branch. Defined in `template/.claude/agents/developer.md`. |
| **pt-developer** | The developer with the ponytail rules (the smallest complete change), same tools and zone. Defined in `template/.claude/agents/pt-developer.md`, in the `ponytail` layer (`wf-full` only); not a role until `apply.sh '.agents.roles["pt-developer"] = "implement"'`, and then the operator starts it in place of the developer. |
| **tester** | Optional role, stage `implement`, zone class A: writes the missing tests for the code of one task. Does not overrule the developer. Rarely used. Defined in `tester.md`. |
| **reviewer** | The agent that reviews the PR of one task from its review packet and ends with a verdict. Defined in `reviewer.md`. The pipeline starts it as the independent reviewer; a project can ask the operator to start it as a subagent (`start: operator`). |
| **independent reviewer** | A reviewer that belongs to the pipeline, not to the operator's session: `review-run.sh` runs a headless Claude Code session (`claude -p`, no operator involved) with the review role's agent file, its tools, the model the developer ran on, the environment text of `agent-start.sh`, `dontAsk` and the project's settings only (240 s limit; its token usage is kept in the state folder for the benchmark), and feeds its final message to the review stage of the pipeline hook. Started by the hook when a PR needs the reviewer agent (`review:agent`). |
| **operator policy** | Two instructions to the operator, set per project in `policy` of `.claude/wf.json` (the operator skill carries their text). `follow`: which class B tasks the reviewer agent reviews: `never`, `non-trivial` (the tasks the operator marks), `strict` (all but the tasks it marks trivial), `always` (default). `review`: which class B tasks the operator reviews itself: `none`, `exception` (default: it takes over when agents hit trouble), `risk` (the tasks it marks high risk), `both`. The operator decides at task creation, so no review is asked for that it will not give. |
| **operator skill** | `.claude/skills/wf-operator/SKILL.md`: the operator's instructions (prompt formats, routing, what to do after a hand-back, the tools). It travels with the project; agents do not load skills. |
| **test driver** | A main session a check script started with `claude -p` (T1, T2), standing in for the operator. Gone: the benchmark now runs through the app (`bench.sh`). |
| **bot accounts** | Forge accounts the pipeline uses so author, approver and merger differ: `bot-dev` (pushes, opens PRs), `bot-review` (posts reviews), `bot-merge` (merges). Agents never hold their tokens. |
| **wf-admin** | Forge admin account used only by the scripts. |

## Work items

| Term | Meaning |
|---|---|
| **task** | One unit of work: an issue in `sample-tasks`. One task becomes one PR. |
| **task number N** | The issue number; the branch is `agent/t<N>`. |
| **target** | A file or folder of the project that a task names (`Target:` first line of the task, `--target` of `task.sh`): where the change goes. At least one is required. |
| **risk label** | `risk:A`, `risk:B` or `risk:C` on a task, from its targets. It predicts the route: A developer only, B developer and the reviews its review labels ask for, C the operator. |
| **review label** | `review:agent` or `review:operator` on a class B task, put by `task.sh` from the operator policy. The pipeline hook asks the forge for that review of the task's PR (`bot-review`, `operator`), and the forge holds the merge until it is in. A task without one merges when CI is green. |
| **risk class** | Class A, B or C of a *change*, decided by the paths it touches (see [RULES.md](RULES.md)); the highest class among the changed files wins. |
| **class C** | CI, ownership and agent settings: `.forgejo/**`, `.github/**`, `.claude/**`, `CLAUDE.md`, `CODEOWNERS`, `Makefile`, `scripts/**`, `.gitignore`. Changed by the operator only. |
| **protected files** | Class C paths. Only `operator`'s force-merge can merge a PR that touches them. |
| **approver** | `risk.<class>.approver` in `.claude/wf.json`: a standing approver of a class, requested by `CODEOWNERS` for every PR of it. Default: none for A and B, `operator` for C. A project may give B one to have the forge hold every class B PR. |
| **approve / `approve.sh`** | The operator's own review of a PR it was asked to review (`review:operator`): an approval as `operator`, which releases its request; the forge then merges by the normal rules. |
| **waive / `waive.sh`** | The operator drops the pending review request of a PR (an exception: it will not wait for the reviewer agent), then wakes the pipeline: a branch that fell behind `main` is updated, the merge is made now when CI is green or scheduled again otherwise. CI and the other merge rules still apply; no force-merge. The operator's judgement, not a review. |
| **PR** | Pull request on the forge: the proposal to merge a branch into `main`. |
| **head / head SHA** | The newest commit of a PR's branch. A review is bound to the head it read. |
| **review request** | The forge asks a person or bot for a review, created from `CODEOWNERS`. The PR cannot merge until it is answered. |
| **review packet** | `.claude/wf/review/t<N>.md`, written by the hook when a PR waits for its review: the PR, its head, the forge's diff and the worktree that holds the branch's files. Agents read it; only the hook writes it. The head it was written for is kept in the state folder. |
| **verdict** | What the reviewer hands in as its final message: `approve` alone, or `request-changes` with one `file` and `change` per required change, at most 8 (posted as `- <file>: <change>` lines). Nothing else exists. |
| **hand-back / final message** | A subagent ends its run with a `SubagentHandback` call; its message is the agent's final message (when the run ends with text instead, that text). The hook reads it from the transcript: for the developer one line, the commit subject and PR title; for the reviewer its verdict. |
| **pipeline message** | What the hook has to say to the operator (the PR, CI, the next step). Shown on the user's screen and kept as the note of the task in the state folder, which the operator asks for with `wf/status.sh PROJECT_DIR --wait N`: the hook starts after the agent has handed back, so nothing can be passed through the agent. |
| **notification** | The pipeline message sent to the channels of the state folder, each only when set: a webhook (`notify-url`, Discord-shaped payload `username`, `content`) and an email (`notify-mail`: SMTP server, sender, recipients, login; subject is the message's first line). `wf/notify.sh` sets, shows, tests and turns off each; `forgejo.sh up` points them at the local receiver and Mailpit when `notify` is true and none is set. Secrets, so never in a project. |

## Pipeline

| Term | Meaning |
|---|---|
| **pipeline** | What starts by itself when an agent finishes: commit, sync, the quick check in a jail, push, PR, scheduled merge, CI, review packet, review, merge. |
| **pipeline hook** | `.claude/hooks/agent-done.sh` in the project: the program that runs the pipeline when a subagent finishes. |
| **hook** | A command Claude Code runs on an event, on the host, with no restriction of its own. The event used here is `SubagentStop`. |
| **feedback** | A hook refusing to let an agent finish and sending it the reason (exit code 2). The agent continues. |
| **strike** | One round of feedback. After 5 the hook gives up and tells the operator. Counted per agent in the state folder. |
| **forge tool** | `.claude/hooks/forge`: a fixed list of verbs per role (`dev`, `review`, `operator`) through which the hook and the operator's scripts reach the forge. Never an agent. |
| **host** | The kind of forge a project is on (`forge.host` of `.claude/wf.json`: `forgejo`, the default, or `github`). Its file `.claude/hooks/host-<name>.sh` does every verb of the forge tool that is not plain git. The stack scripts (`forgejo.sh`, `bootstrap.sh`, `setup.sh`, `seed-tasks.sh`, `bench.sh`) are Forgejo's own; `github-setup.sh` is GitHub's. |
| **GitHub App** | The bots of a project on GitHub: `wf-dev` (pushes, PRs, auto-merge, tasks) and `wf-review` (the review check). Their keys and installation ids are in `github/` of the state folder, and the hook asks GitHub for an installation token (an hour) when it needs one. The operator is the user's own account, with a fine-grained token. |
| **review check** | `wf/review` on GitHub: a check on the PR's head made only by the `wf-review` App (the ruleset pins it to that App). In progress while a review is pending, success when none is, failure after request-changes; it holds the merge where Forgejo's review request does. A new head has its own check, which takes the pending reviews over. |
| **sync** | Rebasing the branch onto the forge's `main` (`forge dev sync`), so it is not an outdated branch. |
| **`refs/wf/main`** | A local copy of the forge's `main`, refreshed by sync; the hook rebases onto it. |
| **outdated branch** | A PR branch that is behind `main`. The forge refuses to merge it. |
| **formatter / `ci.format`** | The project's own optional command in `.claude/wf.json`: the hook runs it, jailed, on the files a developer changed (its arguments, `"$@"`) before committing, so style never reaches the quick check. `sample-app` has `scripts/format.py` (tabs, trailing whitespace, final newline, unused names of one-line imports). |
| **quick check / `ci.fast`** | The project's fast check (lint and the quick tests; `make ci-fast` in `sample-app`), named in `.claude/wf.json`. Run by the hook, in the jail, when a developer finishes. |
| **full check / `ci.full`** | What CI runs on every PR (`make ci` in `sample-app`), written into the CI file at mount. |
| **CI** | Continuous integration: `make ci` (lint, all tests, 100 % coverage, build) run by the forge's runner in a container on every PR. |
| **CI run / CI round** | One CI execution on one head. A round is one fix attempt after a red run. |
| **CI component** | A folder of a project with its own job image, full check, quick check and formatter (`ci.components` of `.claude/wf.json`; a project without the list has one, at the root). The CI file has one job per component and the job `ci`, which runs always and passes only when every component passed: its status `ci / ci (pull_request)` is the one the forge requires. The hook runs the quick check and the formatter of the components a task touches, in their folders. `mount.sh` finds one component per folder below the root that has a toolchain when the root has none. |
| **scheduled merge (auto-merge)** | A merge registered with the forge to happen by itself once checks pass and approvals exist. The pipeline sets it right after each push. |
| **squash merge** | The merge style: all commits of the PR become one commit on `main`. The only one allowed. |
| **force-merge** | A merge by `operator` that overrides the checks. The only way class C lands. |
| **land / `land.sh`** | The operator tool that puts class C files of a project on its main through a PR and a force-merge. |
| **project config / `.claude/wf.json`** | A project's own workflow rules: repositories, CI, risk classes, agent classes. Written by `mount.sh`, changed by `apply.sh`. |
| **apply / `apply.sh`** | Changing a project's rules: edit `.claude/wf.json`, render, land, update the forge's protection. |
| **repair / `repair.sh`** | Putting the wf files of a mounted project (agents, pipeline scripts) back to the package's: it replaces by default what is missing or differs, in the project's checkout, and lands nothing; `--check` only lists. `install.sh` never overwrites. |
| **setup / `setup.sh`** | The forge side of a mounted project: its app and tasks repositories with the profiles' rules; the project is on the forge with a `main` already (GitHub: the user's repository; Forgejo: the user creates it on the stack that `wf/forgejo.sh up` runs and pushes), so the rules are set at once. `install.sh` runs it (`github-setup.sh` on GitHub). |
| **toolchain detection** | `mount.sh` recognising the language toolchain of a project from the marker file of a language pack when the project has no `make ci` target: the job image and the test commands it writes into `.claude/wf.json`. The first pack by name wins when a folder has two. A flag overrides it. |
| **language pack** | `packs/<name>/`, the optional part of wf that knows one language (node, go, rust and python ship): `detect.py` (marker files, job image, test commands) and `reader.py` (its reader). Nothing outside `packs/` names a language; `WF_PACKS` points at another folder. |
| **reader** | The module of a language pack that `model.py` loads from `.claude/hooks/readers/<pack>.py` (`mount.sh` copies one for each language the project has files in): the file extensions it reads, which files are tests, the comment that describes a file, the imports between files. With no reader the architecture model writes nothing. |

## Packaging

| Term | Meaning |
|---|---|
| **layer** | A part of the project that ships on its own: `core`, `agents`, `ponytail`, one per host, and `lab` (`wf/layers.json`). See [packaging.md](packaging.md). |
| **profile** | What a mounted project is: `agents` (the default: the pipeline and the agents) or `ci` (the CI and the risk classes alone, no agents, no tasks repository). `profile` in `.claude/wf.json`, written only for `ci`. The package decides it; `WF_PACKAGE` overrides it in a checkout, for the checks. |
| **package** | A tarball a user downloads: `wf-ci`, `wf-agents` or `wf-full` (each holds the one before it; `wf-ci` installs the `ci` profile, the others the agents), built by `wf/package.sh` from `wf/layers.json`, installed with its `install.sh --host github|forgejo`, which has no profile option. See [packaging.md](packaging.md). |
| **release / `release.sh`** | The published form of the packages: a GitHub release named `v` and the number of the file `VERSION`, holding the three tarballs and `SHA256SUMS`. `wf/release.sh OWNER/REPO` makes it with the operator's token. |

## Agent environment

| Term | Meaning |
|---|---|
| **restricted zone / agent zone** | Where agents live: file tools only (no shell, git or network), reading and writing allowed only on the agent classes' paths (A and B), everything else closed. Agents only compute. |
| **agent classes** | `agents.classes` in `wf.yml` (A and B): the risk classes whose paths agents may read and change. |
| **environment context** | What `agent-start.sh` tells an agent before its first prompt: its tools, what the pipeline does after it, where to start. Generated from the agent's own file; names no folder. |
| **allow-list** | The permission rules in `.claude/settings.json` that open the agent classes' paths and nothing else; with `permissionMode: dontAsk` the rest is refused without a prompt. Holds only when the operator's session is in default mode (a subagent of an auto parent runs in auto). |
| **worktree** | A second working folder of the same git repository. Each subagent gets one under `.claude/worktrees/`. |
| **`isolation: worktree`** | The field in an agent file that makes Claude Code give the subagent its own worktree. |
| **sandbox** | Claude Code's operating-system restriction on shell commands. Not used: agents have no shell, and the operator's shell must reach the forge. |
| **jail** | `.claude/hooks/jail.sh`: a bubblewrap restriction around the quick check when the hook runs it (hooks have no restriction of their own): read-only filesystem, writable worktree, no network, no home folder, the state folder hidden. |
| **access token** | A secret that lets a script use the forge API. Kept in the state folder, never shown, never given to agents. (Not an LLM token.) |
| **native** | Using only Claude Code's built-in features (Agent tool, subagents, worktrees, hooks, permissions) with no orchestration code of our own. |

## Measurement

| Term | Meaning |
|---|---|
| **touch (operator touch)** | One action the operator must perform to move work forward: one prompt to the main session, or one script call or `land.sh` run. Fewer touches = less human driving. T1 needed 16 touches for the six tasks (every script call counted); T2 needs 6 (one prompt per task). |
| **token** | The unit of text a model reads or writes. |
| **input / output** | Prompt tokens not served from cache / tokens the model wrote. |
| **prompt cache** | Storage of an already-sent prompt prefix. **Cache write** = tokens newly stored, with a 5-minute or a 1-hour lifetime (subagents use 5-minute, top-level sessions 1-hour; the 1-hour write costs more). **Cache read** = tokens reused, the cheapest kind. Prices: `docs/data/benchmarks.xml`. |
| **context** | Everything an agent sends in one request: system prompt, tool list, instructions, history. |
| **starting context** | The size of an agent's first request (`first-request-tokens` in the data). |
| **turn** | One model request and answer inside a session. |
| **wall time** | Seconds from start to finish, CI waits included. |
| **cost (USD)** | Tokens times the model's per-token prices, computed by Claude Code per model (all runs used `claude-sonnet-5-5`). An estimate, not a bill. |
| **baseline** | The measured numbers of T2: what a later dispatcher has to beat. |
| **arm** | One variant of a benchmark comparison: the same tasks, model and policy, one thing changed. The developer arm starts `developer`; the pt-developer arm (`bench.sh prepare --pt`) starts `pt-developer`. |
| **benchmark tasks** | The six seeded tasks in `wf/tasks/`: README typo (A), `truncate` (B), word boundary (B), unique words (B), CI timeout (C), `--top N` (B). |

## Checks

| Term | Meaning |
|---|---|
| **`env-check`** | `wf/env-check.sh`: regression of the stack and the forge rules (76 rows, about 4 minutes; `quick`: 16 rows, 8 s). |
| **`phase2-check`** | `wf/phase2-check.sh`: checks without a model of the hook, the jail, mount, setup and the operator tools (95 rows, about 13 minutes). |
| **row** | One line of a check table. Prefixes name the group: `S` scenario, `T` forge tool, `E` stack, `G` gap, `F` forge rule, `H` hook, `J` jail, `M` mount, `P` probe or project, `K` CI component, `GH` the GitHub host. |
| **`github` group** | `wf/phase2-check.sh github`: the GitHub host on a throwaway repository (name `wf-spike…`, in `github/check-repo` of the state folder), live: network, the credentials of `github-setup.sh`, CI minutes. Not part of `all`. Scenarios run two at a time (`GH_PARALLEL`). A connection to GitHub that fails is retried by the host; the group does not run when too many fail. |
| **scratch repo** | A throwaway copy of the repos (`envcheck-app`) so checks never touch `sample-app`. |
| **probe** | A test where an agent is asked to attempt something forbidden; the effect is checked from outside. |

## Out of scope for now

| Term | Meaning |
|---|---|
| **dispatcher / Agent SDK** | A program that runs the agents and the orchestration in code (Anthropic's Agent SDK) to cut cost and operator effort further. Planned, not started. |
| **UI** | A user interface over the workflow. Not started. |
| **Structurizr DSL** | Text format for architecture (C4) models. This repository's own `dev/architecture.dsl` is hand-written; a mounted project gets a generated one (architecture model). |
| **architecture model / `ci.model`** | The Structurizr DSL file `docs/architecture.generated.dsl` of a project's code: a container per top-level folder of class B, a component per code file (described by its first docstring or comment), imports as relationships (what the readers give). `ci.model` in `.claude/wf.json` is the command that makes it, `model.py` by default. `mount.sh` makes the first one; the hook regenerates it after the sync when a task changed class B files and amends it into the developer's commit. |
| **ontology guardrail** | A check of rules about a project's code structure over a graph (facts of the form subject, predicate, object, written in Turtle). The graph comes from the architecture model (components and imports, automatic) plus a **declaration** (code tiers, which doc describes which file, which files a change touched: hand-written). Spiked in a scratchpad on 2026-11-26; not built, not part of the pipeline. Result: [findings.md](findings.md). |
| **SHACL shape** | One rule of the ontology guardrail, written in SHACL (a W3C standard for rules over a graph); a shape that holds a SPARQL query can follow imports through any number of steps. Run by `pyshacl` in the spike. |
| **code tier** | A named group of a project's code files (`core`, `interface` in the spike) with a rule on which tier may import which; declared by hand. Not the `layer` of the packages. |
| **minimal / full package** | Idea to ship the template in two sizes (pipeline only, or with UI and DSL). Not decided. |
| **`agentForge.old`** | The earlier custom runtime, paused. Not part of this project. |
