# Packaging

The project ships as layers, not as one package per forge. A **package** is the files of the layers of a profile and a host; `wf/layers.json` is the one list of
what each layer holds (mount and upgrade read it for the template files, the packages are built from it).

## The layers

| Layer | What it holds | Size (lines of code and config, 2026-11-28) |
|---|---|---|
| `core` | the forge tool (`forge`, `lib.sh`, `paths.py`), `mount.sh`, `apply.sh`, `upgrade.sh`, `land.sh`, `status.sh`, `cfg.py`, `wf.yml` (the defaults of every project and the task labels), the language packs; `README.md` and `docs/usage.md`, the documentation of a package (the rest of `docs/`, the benchmark results, and `dev/` stay in the repository) | 1262 |
| `agents` | the agent files, the pipeline hook and its scripts (`agent-done.sh`, `agent-start.sh`, `before-agent.sh`, `jail.sh`, `review-run.sh`, `model.py`), the operator's skill, the CLAUDE.md skeleton, the opt-in shell role (`developer-shell.md`, `agent-bash.sh`); `task.sh`, `approve.sh`, `waive.sh`, `notify.sh` | 783 |
| `host-github` | `host-github.sh`, the GitHub CI file, `github-setup.sh` | 287 |
| `host-forgejo` | `host-forgejo.sh`, the Forgejo CI file, the stack and its setup (`forgejo.sh`, `bootstrap.sh`, `setup.sh`, `init.sh`), `host-forgejo.yml` (the stack's ports, images and accounts and the forge rules of the two repositories), `Containerfile.wf-tools` (the job image) | 593 |
| `lab` | the checks, the benchmark, the sample project, the receiver, `package.sh`, `release.sh`: what tests and releases this project; `docs/data/benchmarks.xml`, the prices `bench.sh` reads | 2012 |

## The profiles

| Profile | Layers | A project gets | The user supplies |
|---|---|---|---|
| `ci` | `core` + a host | the CI file (one job per component, from the language packs), the risk classes as CODEOWNERS and the forge's rules, auto-merge when the CI is green, class C through `land.sh` and `apply.sh`. No agents, no settings, no tasks repository. | GitHub: the operator's token. Nothing else. |
| `agents` | `core` + `agents` + a host | all of the above, and the developer and reviewer agents with the pipeline hook, the review holds, the tasks | GitHub: the operator's token, two GitHub Apps, a tasks repository |

## The packages

Three packages, each nested in the next, each a tarball built by `wf/package.sh` from `wf/layers.json` (`packages` there lists their layers):

| Package | Layers | Profiles it holds | Files |
|---|---|---|---|
| `wf-ci` | `core`, `host-github`, `host-forgejo` | `ci` | 36 |
| `wf-agents` | `wf-ci` and `agents` | `ci`, `agents` | 55 |
| `wf-full` | `wf-agents` and `lab` (the checks, the benchmark, the sample) | `ci`, `agents` | 89 |

A user downloads one. Both hosts are in each (a few hundred lines), and the host is chosen when installing: `./install.sh PROJECT OWNER/APP --host github|forgejo [--profile ci|agents]`.
The tarball is the tool kit: unpack it anywhere, the tools stay there and `install.sh` (which checks `git`, `jq`, `curl`, `python3` with `yaml`, and `bwrap` for the agents profile, then runs `mount.sh`) copies the
template files of the profile and the host into the project. `PACKAGE` in the folder says which profiles the package holds: `wf-ci` refuses `--profile agents`. The version is the file `VERSION` of this repository (`-dirty` is added to a build of a working tree that differs from its commit); the archives are reproducible (the same commit gives the same bytes)
and `SHA256SUMS` covers the three. The checks `PK1` to `PK3` (`phase2-check.sh package`) build them, check what each holds and does not hold, and install each on a project and use it from its own folder.

## Why layers

- The hosts differ in one file each (the forge tool hands its verbs to `host-<name>.sh`) and a setup script; the other 80% or more is the same. A package per forge would carry
  two copies of the core and drift apart.
- The Forgejo stack is a place to run a forge on one machine. A user on GitHub, or on a Forgejo of their own, does not need it: it belongs with the host `forgejo`, the
  checks and the sample belong to the lab.
- A project records its profile (`profile` in `.claude/wf.json`, absent means `agents`) and its host (`forge.host`); `upgrade.sh` then brings exactly the files of that profile and host up to date. A project grows from `ci` to `agents` by installing the bigger package over it: `mount.sh` only adds.

## Release

`wf/release.sh OWNER/REPO` publishes the packages as the GitHub release `v<VERSION>` of a public repository of the operator's account (the operator's token of the state folder; the repository's description is the line under the title of `README.md`); it refuses an existing tag, so a release is replaced by deleting the old release and its tag first. Published: `v0.1.2` of `ablweb/FlowForge` (2026-11-28); `v0.1.0` (then `ablweb/agentforge-wf`) and `v0.1.1` were published the same day and deleted. The documentation of a package is `README.md` and `docs/usage.md`.

## Not done yet

- The forge side of moving a project from `ci` to `agents`: `mount.sh --profile agents` over a `ci` project adds the agents' files and the agents' part of `wf.json` and changes nothing that exists (check M26), but the tasks repository is made by `setup.sh` or `github-setup.sh`, and that run on a project that was set up with `ci` is not checked.
- A local Forgejo from a package: `init.sh` builds the job image (`Containerfile.wf-tools`, in `host-forgejo`) and `bootstrap.sh` seeds the sample and starts the receiver (`lab`), so it needs `wf-full`; not run live from an unpacked package.
- The `ci` profile on Forgejo mounts and sets up (`setup.sh` skips the tasks repository) but is checked only on GitHub's side of `mount.sh` (checks M23 and M24), not live.
