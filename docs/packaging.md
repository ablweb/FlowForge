# Packaging

The project ships as layers, not as one package per forge. A **package** is the files of the layers of a profile and a host; `wf/layers.json` is the one list of
what each layer holds (mount and upgrade read it for the template files, the packages are built from it).

## The layers

| Layer | What it holds | Size (lines, 2026-11-24) |
|---|---|---|
| `core` | the forge tool (`forge`, `lib.sh`, `paths.py`), `mount.sh`, `apply.sh`, `upgrade.sh`, `land.sh`, `status.sh`, `cfg.py`, `wf.yml`, the language packs | 1221 |
| `agents` | the agent files, the pipeline hook and its scripts (`agent-done.sh`, `agent-start.sh`, `before-agent.sh`, `jail.sh`, `review-run.sh`, `model.py`), the operator's skill, the CLAUDE.md skeleton, the opt-in shell role (`developer-shell.md`, `agent-bash.sh`); `task.sh`, `approve.sh`, `waive.sh`, `notify.sh` | 691 |
| `host-github` | `host-github.sh`, the GitHub CI file, `github-setup.sh` | 287 |
| `host-forgejo` | `host-forgejo.sh`, the Forgejo CI file, the stack and its setup (`forgejo.sh`, `bootstrap.sh`, `setup.sh`, `init.sh`) | 477 |
| `lab` | the checks, the benchmark, the sample project, the receiver: what tests this project, never shipped to a user | 1857 |

## The profiles

| Profile | Layers | A project gets | The user supplies |
|---|---|---|---|
| `ci` | `core` + a host | the CI file (one job per component, from the language packs), the risk classes as CODEOWNERS and the forge's rules, auto-merge when the CI is green, class C through `land.sh` and `apply.sh`. No agents, no settings, no tasks repository. | GitHub: the operator's token. Nothing else. |
| `agents` | `core` + `agents` + a host | all of the above, and the developer and reviewer agents with the pipeline hook, the review holds, the tasks | GitHub: the operator's token, two GitHub Apps, a tasks repository |

A package is a profile on a host: `ci` or `agents`, on `github` or `forgejo`. The `ci` profile is the smaller product and the way in; `agents` adds to it.

## Why layers

- The hosts differ in one file each (the forge tool hands its verbs to `host-<name>.sh`) and a setup script; the other 80% or more is the same. A package per forge would carry
  two copies of the core and drift apart.
- The Forgejo stack is a place to run a forge on one machine. A user on GitHub, or on a Forgejo of their own, does not need it: it belongs with the host `forgejo`, the
  checks and the sample belong to the lab.
- A project records its profile (`profile` in `.claude/wf.json`, absent means `agents`) and its host (`forge.host`); `upgrade.sh` then brings exactly the files of that profile and host up to date.

## Not done yet

- The builder: a script that writes the files of one package from `wf/layers.json` (tools and template) with its install step (`mount.sh`).
- `wf.yml` still holds the Forgejo stack's rules beside the defaults of every project; the Forgejo part belongs to `host-forgejo`.
- The `ci` profile on Forgejo mounts and sets up (`setup.sh` skips the tasks repository) but is checked only on GitHub's side of `mount.sh` (checks M23 and M24), not live.
