# Usage

`PROJECT` is the project's folder, `wf/` the tools of the unpacked package.

## Profiles and hosts

| Profile | Gets | Needs |
|---|---|---|
| `ci` | the CI file, the risk classes (CODEOWNERS and the forge's rules), auto-merge on green CI, class C files only through `land.sh` | GitHub: a token of the owner's account |
| `agents` (default) | all of `ci`, and the developer and reviewer agents with the pipeline hook and the tasks | GitHub: the token, two GitHub Apps, a tasks repository |

A project is on one host, fixed at install: `--host github` or `--host forgejo`. Packages: `wf-ci` holds `ci`; `wf-agents` holds both; `wf-full` adds the checks, the benchmark and the sample project (the setup of a local Forgejo uses it).
To move a `ci` project to `agents`, install `wf-agents` over it with `--profile agents`: it only adds files.

## Set up the forge

**GitHub.** The owner creates the repositories (empty is fine; public, or a paid plan: a free private repository enforces no ruleset): the project's, and for `agents` its tasks repository. Put the credentials in `~/.local/state/wf/run/github/`:

- `operator.token`: a fine-grained token of the owner's account for both repositories (Administration, Contents, Pull requests, Issues, Workflows, Actions, Checks).
- `agents` only: two GitHub Apps installed on both repositories, `wf-dev` (Contents, Pull requests, Issues write; Actions, Checks read) and `wf-review` (Pull requests, Checks write; Contents read), each as `dev.app` / `review.app` (lines `APP_ID=` and `INST_ID=`) and `dev.pem` / `review.pem`.

Then `wf/github-setup.sh PROJECT`: it sets the rules, labels and ruleset and pushes the history if the repository is empty. Safe to rerun.

**Forgejo** (a local forge, needs `podman`, `wf-full`): `wf/init.sh PROJECT [OWNER/APP]` brings up the stack and accounts, mounts, commits the mounted files and sets the project up. Safe to rerun.

## Work

Open PROJECT in the Claude Code app, in **default permission mode** (in auto mode a subagent ignores the agent restrictions). Create a task:

```bash
wf/task.sh PROJECT new "Add truncate" --target src/text.py --body "Truncate long lines."
```

It prints the developer's prompt (`Task #1: Add truncate. Target: src/text.py`), which the session hands to the developer. The pipeline starts the reviewer by itself. The pipeline's word for task 1 (merged, needs a review, stopped):

```bash
wf/status.sh PROJECT --wait 1
```

The project's skill `.claude/skills/wf-operator` tells the session what to do after each word.

| Command | Does |
|---|---|
| `wf/status.sh PROJECT` | tasks, open PRs with CI and reviews, policy, agents |
| `wf/approve.sh PROJECT N` / `wf/waive.sh PROJECT N` | the operator's own approval / drop the reviewer's request in an exception |
| `wf/land.sh -C PROJECT "msg" PATH...` | land class C files (CI, `.claude/`, `CLAUDE.md`, `Makefile`, `scripts/`) through a PR |
| `wf/upgrade.sh PROJECT [--apply]` | show / replace the template files that differ from this package |
| `wf/notify.sh discord URL` / `email TO` | where the pipeline sends its word (`show`, `test`, `off`) |

## Configure

The rules are in `PROJECT/.claude/wf.json` and change only through `wf/apply.sh PROJECT 'FILTER'`, a `jq` filter (it checks, renders `settings.json` and `CODEOWNERS`, lands them, updates the forge). Filters:

| Goal | FILTER |
|---|---|
| The CI command | `.ci.full = "npm test"` |
| The quick check (jailed, no network) | `.ci.fast = "npm run lint"` |
| Agents may change `lib/`, reviewed | `.risk.B.paths += ["lib/**"]` |
| Operator only | `.risk.C.paths += ["Dockerfile"]` |
| Review all class B tasks but the trivial ones | `.policy.follow = "strict"` |

- `ci`: `image`, `full`, `fast`, `format`, `model`, `components` (one per folder). `mount.sh` picks them from the project's toolchain (language packs: node, go, rust, python; or a `make ci` target).
- `risk`: the class of a PR is the highest of its changed paths. **A** `docs/**`, `tests/**`, `*.md`: merges on green CI. **B** `src/**`: reviewed as the policy says. **C** CI, `.claude/`, `CLAUDE.md`, `CODEOWNERS`, `Makefile`, `scripts/`, `.gitignore`: only the operator.
- `policy.follow`: `never | non-trivial | strict | always` (default) reviews by the reviewer agent. `policy.review`: `none | exception (default) | risk | both` reviews by the operator.
- `agents.classes`: the classes agents may read and write (default A and B). Agents have file tools only: no shell, no git, no credentials.

## Add an agent role

A role is an agent file plus its stage in `wf.json`.

1. Write `PROJECT/.claude/agents/NAME.md` (start from `developer.md` or `reviewer.md`):

   ```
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

   A reviewer has `tools: Read, Glob, Grep` and no `isolation`; `isolation: worktree` is for a role that writes.

2. Register it and land the file: `wf/apply.sh PROJECT '.agents.roles["NAME"] = "implement"' --file .claude/agents/NAME.md`

   | Stage | The pipeline | Tools |
   |---|---|---|
   | `implement` | ships the files it changed: commit, check, PR, CI | Edit or Write |
   | `review` | posts its verdict (`approve` or `request-changes`) | no Edit or Write |
   | `report` | ships nothing; the final message goes to the operator | no Edit or Write |

   Options as an object: `{"stage": "implement", "classes": ["A"]}` narrows the zone; `{"stage": "implement", "shell": true}` with `Bash` in `tools` gives a shell that runs in a jail; `{"stage": "review", "start": "operator"}` leaves starting the reviewer to the operator. `apply.sh` refuses a role that breaks these rules.
3. Hand tasks to it with `subagent_type: NAME`. Shipped, not yet roles: `pt-developer` (smallest complete change), `developer-shell` (a jailed shell to run tests); register them the same way.

## Limits

Tested with Claude Code on GitHub and on a local Forgejo; see [the benchmark results](https://github.com/ablweb/FlowForge/blob/main/docs/benchmark.md) for what the agents cost. Accept-edits and bypass permission modes are untested. The jail needs `bwrap`.
