# FlowForge

A complete CI/CD pipeline for GitHub or Forgejo projects, built to work with Claude Code agents: risk-routed pull requests, CI gates, independent review and auto-merge.

## About

FlowForge is a pipeline from task to merge. Every change reaches `main` as a pull request that passes a jailed quick check, CI and a review chosen by the risk of the changed paths, and the forge merges it. Claude Code agents do the work inside this pipeline: the main session acts as operator and hands tasks to developer and reviewer subagents with file tools only, and a `SubagentStop` hook runs each step (commit, push, pull request, CI wait, review). The pipeline also stands without agents: the `ci` profile installs the CI workflow, risk classes and forge rules alone. Author, approver and merger are always different identities.

## Getting Started

### Prerequisites

- `git`, `jq`, `curl`
- `python3` with PyYAML
- [Claude Code](https://claude.com/claude-code) and `bwrap` (bubblewrap) for the agents
- `podman` for a local Forgejo
- On GitHub: a token, and for the agents two GitHub Apps (see [docs/usage.md](docs/usage.md))

### Installation

Download a package from the [latest release](https://github.com/ablweb/FlowForge/releases/latest) and unpack it:

```bash
tar xzf wf-agents-*.tar.gz && cd wf-agents-*/
```

Mount the pipeline on your project:

```bash
./install.sh ~/my-app OWNER/my-app --host github
```

Commit the mounted files:

```bash
git -C ~/my-app add -A && git -C ~/my-app commit -m "chore: mount the pipeline"
```

Set up the forge:

```bash
wf/github-setup.sh ~/my-app
```

The package decides what is installed, with no further option; `--host forgejo` targets a local Forgejo, where `wf/init.sh ~/my-app` replaces the commit and setup steps. Install never overwrites a file. To replace a broken or outdated wf file in the project (nothing is committed or landed):

```bash
wf/repair.sh ~/my-app
```

| Package | Holds |
|---|---|
| `wf-ci` | CI workflow, risk classes, forge rules; no agents |
| `wf-agents` | `wf-ci` plus roles, pipeline hook, review and tasks |
| `wf-full` | `wf-agents` plus the `pt-developer` role (ponytail rules) |

## Usage

Open your project in the Claude Code app in default permission mode, then create a task:

```bash
wf/task.sh ~/my-app new "Add truncate" --target src/text.py
```

The command prints the developer's prompt; hand it to the developer subagent. Then follow the pipeline's word for task 1 (merged, needs a review, stopped):

```bash
wf/status.sh ~/my-app --wait 1
```

Setup, configuration and new agent roles are described in [docs/usage.md](docs/usage.md).

## How It Works

| Class | Changed paths | Merge rule |
|---|---|---|
| A | docs, tests | on green CI |
| B | source | after the review the policy asks for |
| C | CI, `.claude/`, `CLAUDE.md`, `Makefile`, `scripts/` | only through the operator |

Roles are Claude Code agent files: `developer`, `reviewer`, `tester`, `pt-developer`, `developer-shell`. The quick check, formatter and model run in a `bubblewrap` jail with no network, home folder or tokens. Language packs for Node, Go, Rust and Python pick the CI job image and test commands.

## Project Structure

```
wf/           stack and operator tools (install, apply, land, task, status, ...)
template/     files a project receives
packs/        language packs: go, node, python, rust
sample-app/   sample project for the checks and benchmark
tasks-repo/   sample tasks repository
docs/         usage guide, benchmark results and data
dev/          notes for working on FlowForge
```

## Testing

```bash
make check
```

`make check` runs the quick stack check (about 8 s). `make regress` runs the full regression (about 18 minutes); never run two check groups at once, as they share scratch repositories.

## Documentation

- [docs/usage.md](docs/usage.md): setup, use, configuration, adding an agent role
- [docs/benchmark.md](docs/benchmark.md): benchmark results
- [dev/README.md](dev/README.md): working on FlowForge
