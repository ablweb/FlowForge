# Usage

This guide covers setting up the forge, working with tasks, configuring the rules and adding agent roles. In the commands, `~/my-app` is the project's folder and `wf/` holds the tools of the unpacked package.

## Profiles and Hosts

| Profile | Gets | Needs |
|---|---|---|
| `ci` | The CI file, the risk classes (CODEOWNERS and the forge's rules), auto-merge on green CI, class C files only through `land.sh` | GitHub: a token of the owner's account. Forgejo: the `operator` account and its token |
| `agents` (default) | All of `ci`, plus the developer and reviewer agents with the pipeline hook and the tasks | GitHub: the token, two GitHub Apps, a tasks repository. Forgejo: the three bot accounts and their tokens, a tasks repository |

A project is on one host, fixed at install: `--host github` or `--host forgejo`. The package decides the profile: `wf-ci` installs `ci`, `wf-agents` installs `agents`, and `wf-full` installs `agents` plus the `pt-developer` role. There is no profile option.

To move a `ci` project to `agents`, install `wf-agents` over it; install only adds files.

## Set Up the Forge

### GitHub

The owner creates the repositories (empty is fine). They must be public, or on a paid plan: a free private repository enforces no ruleset. One is the project's, and the `agents` profile adds a tasks repository.

Put the credentials in `~/.local/state/wf/run/github/`:

- `operator.token`: a fine-grained token of the owner's account for both repositories (Administration, Contents, Pull requests, Issues, Workflows, Actions, Checks).
- `dev.app` and `dev.pem` (`agents` only): the GitHub App `wf-dev`, installed on both repositories, with Contents, Pull requests and Issues write and Actions and Checks read. The `.app` file holds the lines `APP_ID=` and `INST_ID=`.
- `review.app` and `review.pem` (`agents` only): the GitHub App `wf-review`, installed on both repositories, with Pull requests and Checks write and Contents read.

`install.sh` checks these files and the repositories, then sets the squash-only merge, the auto-merge, the labels and the ruleset. The project must already be on GitHub with a `main`, since the ruleset would refuse that first push. Nothing is pushed by `install.sh`; the mounted files reach `main` through the `wf/land.sh` command it prints.

### Forgejo

The Forgejo is the user's, anywhere: Actions enabled, and a runner with the label `docker` (the job image is the language's public image, or the one of `--image`). Prepare:

- Accounts: `operator`, the owner of the repositories, and, for the `agents` profile, `bot-dev`, `bot-review` and `bot-merge`.
- A token of each account, saved in `~/.local/state/wf/run/` as `ACCOUNT.hdr` with the one line `Authorization: token TOKEN` (for example `operator.hdr`). Scopes: `operator` all; `bot-dev` write:repository, write:issue, read:user; `bot-review` write:repository, read:issue, read:user; `bot-merge` write:repository, read:user.
- The repositories, created as `operator`: the project's, with its `main` pushed (a protected `main` refuses a first push), and for the `agents` profile a private tasks repository (`OWNER/APP-tasks` by default).
- `origin` of the project set to its repository, as `https://HOST/OWNER/APP.git`: the address of the Forgejo is taken from it.

`install.sh --host forgejo` checks the tokens and the repositories, then sets the bots as collaborators, the settings, the labels and the protection of `main`. Nothing is pushed by `install.sh`; the mounted files reach `main` through the `wf/land.sh` command it prints.

## Work with the Agents

Open the project in the Claude Code app in **default permission mode**. In auto mode a subagent ignores the agent restrictions. Describe the change in plain language. The session follows the project's skill `.claude/skills/wf-operator`: it creates a task, starts the developer agent, reads the pipeline's word (merged, changes requested, a review waiting for the owner, stopped) and acts on it. The pipeline starts the reviewer by itself. The owner approves each command the session proposes.

These tools are the session's; they can also be run by hand:

| Command | Does |
|---|---|
| `wf/task.sh ~/my-app new TITLE --target PATH` | Creates a task and prints the developer's prompt |
| `wf/status.sh ~/my-app [--wait N]` | Shows tasks, open pull requests with CI and reviews, the policy and the agents; `--wait N` prints the pipeline's word for task N |
| `wf/approve.sh ~/my-app N` | Gives the operator's own approval to pull request N |
| `wf/waive.sh ~/my-app N` | Drops the reviewer's request in an exception |
| `wf/land.sh -C ~/my-app "msg" PATH...` | Lands class C files (CI, `.claude/`, `CLAUDE.md`, `Makefile`, `scripts/`) through a pull request |
| `wf/repair.sh ~/my-app` | Replaces, in the project, the wf files that are broken or differ from the package; commits and lands nothing (`--check` only lists them) |
| `wf/notify.sh discord URL` | Sends the pipeline's word to a Discord webhook |
| `wf/notify.sh email TO` | Sends the pipeline's word to an email address |

`notify.sh` also takes `show`, `test` and `off`.

## Configure the Rules

The rules are in `.claude/wf.json` of the project and change only through `apply.sh`. It takes a `jq` filter, checks the result, renders `settings.json` and `CODEOWNERS`, lands them and updates the forge:

```bash
wf/apply.sh ~/my-app '.ci.full = "npm test"'
```

Common filters:

| Goal | Filter |
|---|---|
| The CI command | `.ci.full = "npm test"` |
| The quick check (jailed, no network) | `.ci.fast = "npm run lint"` |
| Agents may change `lib/`, reviewed | `.risk.B.paths += ["lib/**"]` |
| Operator only | `.risk.C.paths += ["Dockerfile"]` |
| Review all class B tasks but the trivial ones | `.policy.follow = "strict"` |

The sections of `wf.json`:

- `ci`: `image`, `full`, `fast`, `format`, `model` and `components` (one per folder). `mount.sh` picks them from the project's toolchain (language packs for Node, Go, Rust and Python, or a `make ci` target).
- `risk`: the class of a pull request is the highest of its changed paths. Class **A** is `docs/**`, `tests/**` and `*.md`, and merges on green CI. Class **B** is `src/**`, reviewed as the policy says. Class **C** is CI, `.claude/`, `CLAUDE.md`, `CODEOWNERS`, `Makefile`, `scripts/` and `.gitignore`, and goes only through the operator.
- `policy.follow`: `never`, `non-trivial`, `strict` or `always` (default) sets which reviews the reviewer agent does. `policy.review`: `none`, `exception` (default), `risk` or `both` sets which reviews the operator does.
- `agents.classes`: the classes agents may read and write (default A and B). Agents have file tools only: no shell, no git, no credentials.

## Add an Agent Role

A role is an agent file plus its stage in `wf.json`.

### 1. Write the agent file

Create `.claude/agents/NAME.md` in the project, starting from `developer.md` or `reviewer.md`:

```markdown
---
name: NAME
description: one line
tools: Read, Edit, Write, Glob, Grep
model: inherit
isolation: worktree
permissionMode: dontAsk
---
Style and judgement only. The pipeline tells the agent its environment and the form of its final message.
```

A reviewer has `tools: Read, Glob, Grep` and no `isolation`. Use `isolation: worktree` for a role that writes.

### 2. Register the role

This registers the role and lands the agent file through a pull request:

```bash
wf/apply.sh ~/my-app '.agents.roles["NAME"] = "implement"' --file .claude/agents/NAME.md
```

The value is the stage of the role:

| Stage | The pipeline | Tools |
|---|---|---|
| `implement` | Ships the files the role changed: commit, check, pull request, CI | Edit or Write |
| `review` | Posts the verdict (`approve` or `request-changes`) | No Edit or Write |
| `report` | Ships nothing; the final message goes to the operator | No Edit or Write |

A role can also be an object:

- `{"stage": "implement", "classes": ["A"]}` narrows the zone the role may change.
- `{"stage": "implement", "shell": true}` with `Bash` in `tools` gives a shell that runs in the jail.
- `{"stage": "review", "start": "operator"}` leaves starting the reviewer to the operator.

`apply.sh` refuses a role that breaks these rules.

### 3. Hand tasks to the role

The session starts the role with `subagent_type: NAME`. Two roles ship without being registered: `developer-shell` (a jailed shell to run tests) in `wf-agents` and `wf-full`, and `pt-developer` (the smallest complete change) in `wf-full` only. Register them the same way.

## Limits

FlowForge is tested with Claude Code on GitHub and on a local Forgejo. The [benchmark results](https://github.com/ablweb/FlowForge/blob/main/docs/benchmark.md) show what the agents cost. The accept-edits and bypass permission modes are untested. The jail needs `bwrap`.
