# FlowForge

Agentic CI/CD for Claude Code projects: AI developer and reviewer agents write and review pull requests behind CI gates and risk-based review, with auto-merge on GitHub or Forgejo.

## About

FlowForge turns an existing Git project into a pipeline where AI coding agents do the routine work and a CI/CD workflow keeps them in check. Ask a Claude Code session for a change in plain language: a developer agent implements it in an isolated copy of the project, the pipeline checks the result, opens a pull request and waits for CI, an independent reviewer agent reviews it, and the forge merges it.

**Safe autonomy.** Agents only read and write source, tests and docs. They have no shell, no git and no credentials; the pipeline alone talks to the forge. Quick checks and formatters run in a sandbox without network access. Author, reviewer and merger are separate identities.

**Risk-based gates.** The paths a change touches decide how it merges:

| Class | Paths | Merge |
|---|---|---|
| A | docs, tests | automatically when CI is green |
| B | source code | after review by the reviewer agent (configurable policy) |
| C | CI files, `.claude/`, `CLAUDE.md`, `Makefile`, `scripts/` | only landed by the owner |

**CI that fits the project.** The CI workflow (GitHub Actions or Forgejo Actions) is generated from the project's toolchain: Node, Go, Rust and Python are detected, `make ci` is honoured, and monorepos get one job per folder. Branch protection or a GitHub ruleset, `CODEOWNERS`, squash-only merges and auto-merge are set up from one rules file, `.claude/wf.json`.

**More.** The reviewer and tester roles are ready, `pt-developer` (smallest-change rules) and a jailed shell role can be switched on, and new roles are plain agent files. A C4 architecture model of the code is kept current by the pipeline, and progress is sent to Discord or email. A CI-only package installs the gates without any agents.

## Packages

| Package | Holds |
|---|---|
| `wf-ci` | CI workflow, risk classes, forge rules; no agents |
| `wf-agents` | `wf-ci` plus the developer and reviewer agents, the pipeline hook, review and tasks |
| `wf-full` | `wf-agents` plus the `pt-developer` role (ponytail rules) |

All three support both GitHub and Forgejo.

## Dependencies

- `git`, `jq`, `curl`
- `python3` with PyYAML
- `podman` with `--host forgejo` (Forgejo and its CI runner run as containers)

## Installation

Download a package from the [latest release](https://github.com/ablweb/FlowForge/releases/latest) and unpack it:

```bash
tar xzf wf-agents-*.tar.gz
```

```bash
cd wf-agents-*/
```

### 1. Put the project on the forge

#### GitHub

1. Push the project to a GitHub repository with a `main` branch. The repository must be public, or on a paid plan.
2. For the agents (`wf-agents`), create a second, empty repository for the tasks. Make it private.
3. Create a fine-grained personal access token of the repository owner's account, with access to both repositories and these permissions: Administration, Contents, Pull requests, Issues, Workflows, Actions and Checks. Save it as `~/.local/state/wf/run/github/operator.token`.
4. For the agents, create two GitHub Apps and install both on the two repositories:
   - `wf-dev`: Contents, Pull requests and Issues read and write; Actions and Checks read.
   - `wf-review`: Pull requests and Checks read and write; Contents read.
5. For each App, generate a private key and save it as `dev.pem` and `review.pem` in `~/.local/state/wf/run/github/`. Save the App ID and the installation ID (the number at the end of the installation's settings URL) as the two lines `APP_ID=` and `INST_ID=` in `dev.app` and `review.app` in the same folder.

#### Forgejo

`--host forgejo` is the local Forgejo that the package runs as containers (`podman`); an existing Forgejo elsewhere is not supported.

1. Start it. It builds the job image, starts Forgejo (at `http://localhost:3100`) with its CI runner, and creates the accounts:

```bash
wf/forgejo.sh up
```

2. Sign in at `http://localhost:3100` as `operator`; the password is `WF_PASSWORD` in `~/.local/state/wf/run/operator.env`.
3. Create an empty repository `my-app` (no README, no license), owned by `operator`.
4. Push the project to it, with `operator` and the same password:

```bash
git -C ~/my-app push http://localhost:3100/operator/my-app.git HEAD:main
```

The install creates the private tasks repository (`my-app-tasks`) of the agents and sets `origin` of the project to the forge.

### 2. Install

Mount the workflow files on the project and set the forge rules:

```bash
./install.sh ~/my-app OWNER/my-app --host github
```

On Forgejo, use `operator/my-app` and `--host forgejo`:

```bash
./install.sh ~/my-app operator/my-app --host forgejo
```

### 3. Land the mounted files

The install ends by printing a `wf/land.sh` command. Run it to put the mounted files on `main` through a pull request.

### Repair

Replace broken or outdated workflow files in a project:

```bash
wf/repair.sh ~/my-app
```

## Usage

Open the project in the Claude Code app, in default permission mode, and describe the change:

> Add a `truncate(text, n)` helper to `src/text.py` with tests.

The session follows the project's `wf-operator` skill. It creates a task, starts the developer agent, waits for the pipeline and reports the outcome: merged, changes requested by the reviewer, a review waiting for the owner, or stopped with a reason. Approve the commands it proposes. Changes to CI files or to the workflow rules go through `wf/land.sh` and `wf/apply.sh`, which the session runs on request. The scripts `wf/task.sh`, `wf/status.sh` and `wf/approve.sh` are the session's tools; they can also be run by hand.

With `wf-ci`, work as usual: open pull requests, and the CI gates, risk rules and auto-merge apply.

## Documentation

- [docs/usage.md](docs/usage.md): forge setup, configuration, adding an agent role
- [Benchmark results](https://github.com/ablweb/FlowForge/blob/main/docs/benchmark.md)
- [Development notes](https://github.com/ablweb/FlowForge/blob/main/dev/README.md)
