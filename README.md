# FlowForge

A CI/CD workflow you mount on a git project and drive from Claude Code: developer and reviewer subagents with file tools only write and review the change, a hook ships it (check, PR, CI, review), and the forge merges. GitHub or Forgejo.

## How it works

```
you (Claude Code session) ─▶ developer subagent ─ finishes ─▶ pipeline hook ─▶ PR ─▶ CI ─▶ reviewer subagent ─▶ forge merges
                              own worktree, file tools only    commit, jailed check, push
```

- Agents have no shell, git or credentials; only the hook talks to the forge.
- The changed paths set the risk class: **A** (docs, tests) merges on green CI, **B** (source) is reviewed as your policy says, **C** (CI, `.claude/`, config) is yours alone.
- The rules are one file, `.claude/wf.json`, changed through `wf/apply.sh`.

## Install

Needs `git`, `jq`, `curl`, `python3` with PyYAML and [Claude Code](https://claude.com/claude-code); `bwrap` for the agents, `podman` for a local Forgejo.
Take a package from the [latest release](https://github.com/ablweb/FlowForge/releases/latest): `wf-ci` (CI and risk rules only), `wf-agents` (adds the agents), `wf-full` (adds the checks, the benchmark and the sample). `SHA256SUMS` covers them.

```
tar xzf wf-agents-*.tar.gz && cd wf-agents-*/
./install.sh ~/my-app OWNER/my-app --host github       # --profile ci for the CI and risk rules alone
git -C ~/my-app add -A && git -C ~/my-app commit -m "chore: mount the workflow"
wf/github-setup.sh ~/my-app                            # needs your token and Apps: docs/usage.md
```

A local Forgejo instead (`wf-full`): `wf/init.sh ~/my-app`.

## Use

Open the project in the Claude Code app in default permission mode, then:

```
wf/task.sh ~/my-app new "Add truncate" --target src/text.py   # prints the developer's prompt: hand it to the developer
wf/status.sh ~/my-app --wait 1                                 # the pipeline's word: merged, needs a review, stopped
```

Setup, configuration and adding an agent role: [docs/usage.md](docs/usage.md).

## Benchmark

Six tasks on a sample project, model `claude-sonnet-5-5`, agents only (the operator is not measured); every task merged in every run.

| Five tasks | Scripted launcher | FlowForge (subagents and hook) |
|---|---|---|
| Agents' cost | $0.480 | $0.340 |
| Model requests | 85 | 47 |
| Operator touches (six tasks) | 16 | 6 |

| Developer role, mean of two runs | `developer` | `pt-developer` (smallest change) |
|---|---|---|
| Lines added | 218 | 126.5 (-42 %) |
| Agents' cost | $0.345 | $0.276 (-20 %, within the spread between runs) |

Per task, per run and what the data cannot say: [docs/benchmark.md](docs/benchmark.md).

## Docs

- [docs/usage.md](docs/usage.md): setup, use, configuration, a new agent role
- [docs/benchmark.md](docs/benchmark.md): the results
- [dev/](dev/README.md): glossary, components, rules and checks, for working on FlowForge itself
