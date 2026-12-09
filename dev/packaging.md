# Packaging

The project ships as layers, not one package per forge. A **package** is the files of its layers and the host the user chooses; `wf/layers.json` is the one list of what each layer holds (mount and repair read it for the template files, the packages are built from it). A package decides what it installs: there is no profile option in `install.sh`.

## The layers

| Layer | What it holds | Size (lines of code and config, 2026-11-28) |
|---|---|---|
| `core` | the forge tool (`forge`, `lib.sh`, `paths.py`), `install.sh`, `mount.sh`, `apply.sh`, `repair.sh`, `land.sh`, `status.sh`, `cfg.py`, `wf.yml` (the defaults of every project and the task labels), the language packs; `README.md` and `docs/usage.md`, the documentation of a package (the rest of `docs/`, the benchmark results and `dev/` stay in the repository) | 1284 |
| `agents` | the agent files (`developer`, `reviewer`, `tester`), the pipeline hook and its scripts (`agent-done.sh`, `agent-start.sh`, `before-agent.sh`, `jail.sh`, `review-run.sh`, `model.py`), the operator's skill, the CLAUDE.md skeleton, the opt-in shell role (`developer-shell.md`, `agent-bash.sh`); `task.sh`, `approve.sh`, `waive.sh`, `notify.sh` | 723 |
| `ponytail` | `pt-developer.md` (the developer with the ponytail rules) and its licence | 60 |
| `host-github` | `host-github.sh`, the GitHub CI file, `github-setup.sh` | 287 |
| `host-forgejo` | `host-forgejo.sh`, the Forgejo CI file, the stack and its setup (`forgejo.sh`, `bootstrap.sh`, `setup.sh`), `host-forgejo.yml` (ports, images and accounts of the stack, the forge rules of the two repositories), `receiver.py` (the webhook stub of the stack), `Containerfile.wf-tools` (the job image) | 618 |
| `lab` | what tests and releases this project, in no package: the checks, the benchmark, the sample project, `package.sh`, `release.sh`; `docs/data/benchmarks.xml`, the prices `bench.sh` reads | 1985 |

## The packages

Three packages, each a tarball built by `wf/package.sh` from `wf/layers.json` (`packages` there lists their layers). Each installs the profile it is named for:

| Package | Layers | Installs on a project | Files |
|---|---|---|---|
| `wf-ci` | `core`, both hosts | the CI file (one job per component, from the language packs), the risk classes as CODEOWNERS and the forge's rules, auto-merge when CI is green, class C through `land.sh` and `apply.sh`; no agents, settings or tasks repository. `wf.json` says `profile: ci`. | 36 |
| `wf-agents` | `wf-ci` and `agents` | all of the above, plus the developer, reviewer, tester and shell roles, the pipeline hook, the review holds and the tasks | 53 |
| `wf-full` | `wf-agents` and `ponytail` | all of `wf-agents`, plus the `pt-developer` role; nothing else differs | 55 |

What is installed is the package's alone: the user supplies `--host github|forgejo` and the project, and no profile. A project of `wf-ci` has `profile: ci` in `.claude/wf.json`; one of `wf-agents` or `wf-full` has no `profile` key (the default, `agents`), so the scripts keep reading ci or agents only.

A user downloads one. Both hosts are in each (a few hundred lines) and the host is chosen at install: `./install.sh PROJECT OWNER/APP --host github|forgejo`.
The tarball is the tool kit: unpack it anywhere, the tools stay there. `install.sh` is the one entry, a single idempotent run: it checks `git`, `jq`, `curl`, `python3` with `yaml` (and `bwrap` for the agents, `podman` for Forgejo), runs `mount.sh`, which copies the template files of the package and host into the project, conservatively (nothing that exists is overwritten), then the host's setup (`github-setup.sh`, `setup.sh`): the credentials and repositories are checked and the rules set (GitHub ruleset, Forgejo protection). The project must already be on the forge with a `main`, as with any pipeline that protects its default branch: on GitHub the user's repository, on Forgejo the user creates it on the stack that `wf/forgejo.sh up` runs and pushes. `install.sh` adds, commits and pushes nothing, and prints the `land.sh` command that lands the mounted files as the onboarding pull request. `PACKAGE` in the folder says which package it is. An option a package does not take is not known to it (`wf-ci` knows no tasks repository and no `--model`; no package knows `--profile`): `mount.sh` says what the package takes and installs nothing. `wf/repair.sh PROJECT` is the other way in: it replaces, in the project's checkout, every wf file of the package that is missing or differs, and renders `settings.json` and `CODEOWNERS` again, by default (`--check` only lists them and changes nothing); it lands nothing and starts no pipeline, since the repair of the infrastructure does not run on the infrastructure, and it leaves `CLAUDE.md`, the CI file and `wf.json`. The version is the file `VERSION` (`-dirty` is added to a build of a working tree that differs from its commit); the archives are reproducible (the same commit gives the same bytes) and `SHA256SUMS` covers the three. The checks `PK1` to `PK3` (`phase2-check.sh package`) build them, check what each holds and does not hold, install each on a project and repair a broken file from its own folder.

In a repository checkout (no `PACKAGE`) the tool kit is `full` (and holds the lab); `WF_PACKAGE=ci|agents|full` overrides it for the checks.

## Why layers

- The hosts differ in one file each (the forge tool hands its verbs to `host-<name>.sh`) and a setup script; the other 80 % or more is the same. A package per forge would carry two copies of the core and drift apart.
- The Forgejo stack is a place to run a forge on one machine. A user on GitHub, or on a Forgejo of their own, does not need it: it belongs with the host `forgejo` (`bootstrap.sh` makes the accounts alone when the package has no sample project); the checks and the sample belong to the lab, which ships in no package.
- A project records its host (`forge.host`) and, for ci, its profile; `repair.sh` then replaces exactly the files of that host and of what the project has. A project grows from `wf-ci` to `wf-agents` by installing the bigger package over it: `install.sh` only adds.

## Release

`wf/release.sh OWNER/REPO` publishes the packages as the GitHub release `v<VERSION>` of a public repository of the operator's account (the operator's token of the state folder; the repository's description is the line under the title of `README.md`). It refuses an existing tag, so a release is replaced by deleting the old release and its tag first. Published: `v0.1.4` of `ablweb/FlowForge` (2026-12-08); `v0.1.0` (then `ablweb/agentforge-wf`) to `v0.1.3` were published earlier and deleted. The documentation of a package is `README.md` and `docs/usage.md`.

## Not done yet

- The forge side of moving a project from `wf-ci` to `wf-agents`: installing `wf-agents` over a `wf-ci` project adds the agents' files and the agents' part of `wf.json` and changes nothing that exists (check M26), but the tasks repository is made by `setup.sh` or `github-setup.sh`, and that run on a project set up with `ci` is not checked.
- A local Forgejo from a package: `forgejo.sh up` builds the job image and the stack starts the receiver (both in `host-forgejo`), and `bootstrap.sh` skips the sample the package does not carry; not run live from an unpacked package (the checks run it from the checkout).
- `wf-ci` on Forgejo mounts and sets up (`setup.sh` skips the tasks repository) but is checked only on GitHub's side of `mount.sh` (checks M23 and M24), not live.
