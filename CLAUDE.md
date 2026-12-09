# FlowForge (`wf`): the workflow template project

A mountable CI/CD workflow for Claude Code projects on GitHub or a local Forgejo: an operator (the main session) hands tasks to developer and
reviewer subagents with file tools only; a SubagentStop hook runs the pipeline (commit, jailed quick check, push, PR, CI, review
packet, verdict); the forge merges. Read `README.md` and `docs/usage.md` (what a user reads), then `dev/README.md`, `dev/GLOSSARY.md`, `dev/COMPONENTS.md`, `dev/RULES.md`.

## How to work here

- You are the Operator. Start agents with the Agent tool, never `claude -p`. Run in default permission mode, not auto.
- The docs of `dev/` use only terms of `dev/GLOSSARY.md`; add a new term there first. Keep every doc number (rows, seconds) true to the last run.
- The user's docs (`README.md`, `docs/`) are short and plain: the line under the README title is the GitHub description (`wf/release.sh` reads it); the packages carry `README.md` and `docs/usage.md` only (steps in the imperative, no `I`, one command per code snippet, no comments in commands; usage is with Claude Code and the agents first, the scripts are the session's tools); the benchmark numbers of `docs/benchmark.md` come from `docs/data/`.
- Commit only when the user says so. Answers short. No new mechanism without a measured need.
- Permissions live in one place (Claude Code's settings and agent files). A gap in Claude Code becomes a documented operator
  requirement, not a second enforcement layer. Agents are never told what they may not touch: the system refuses.
- Class C files (CI, `.claude/`, `CLAUDE.md`, `CODEOWNERS`, `Makefile`, `scripts/`, `.gitignore`) of a mounted project change through
  `wf/land.sh` or `wf/apply.sh`, never by an agent.

## Checks

- `wf/env-check.sh quick` (8 s), `wf/env-check.sh` (about 4 minutes): the stack and the forge rules.
- `wf/phase2-check.sh hook|autoreview|model|components|hookpar|jail|mount|project|package|all` (all: about 13 minutes): the hook, the jail, mount, apply, setup, task, status, the CI components.
- `wf/phase2-check.sh github` (20 to 40 minutes by the connection, live on a throwaway GitHub repository, not in `all`): needs network and the credentials of `wf/github-setup.sh`.
- Never run two check groups at once: they share the scratch repositories. A regression run may be cut short when the user says so.
- Benchmark: `wf/bench.sh prepare`, one operator session in the app, `wf/bench.sh collect`. Agents only; the operator is not measured.
  Last runs (9 to 12, 2026-11-10/14): all tasks merged, agents $0.336, $0.501, (operator approves, no reviewer) $0.244 and (independent reviewer, run 12) $0.315 against the T2 baseline $0.340; the spread between runs is large (`docs/benchmark.md`).
  Runs 13 to 16 (2026-11-24, two of each arm): all tasks merged; the `pt-developer` arm added 42 % fewer lines (126.5 against 218) and used 32 % fewer developer output tokens, agents $0.234 and $0.318 against $0.348 and $0.342; cache writes did not move (`docs/benchmark.md`).

## Where things are

- `wf/` operator tools (`install.sh` (the one entry: mount and forge side, pushes nothing), `mount.sh`, `setup.sh`, `apply.sh`, `repair.sh`, `task.sh`, `approve.sh`, `waive.sh`, `status.sh`,
  `land.sh`, `notify.sh`, `github-setup.sh`, `package.sh`, `release.sh`: `VERSION` is the release number) and the lab's local Forgejo (`forgejo.sh up|status|down`, `bootstrap.sh`, `lab.yml`: in no package, the user's Forgejo is their own); `template/` is what a project gets; `packs/` are the optional language packs (the only place that names a language); `sample-app/` and `tasks-repo/` are the sample; `docs/data/` holds the benchmark tables, `dev/data/` the last result of each check.
- Secrets: `~/.local/state/wf/run` (tokens, hook state). Never print them.
- `../agentForge.old` is the paused earlier runtime: not part of this project.

## Future, not started

Agent SDK dispatcher, a status UI.
