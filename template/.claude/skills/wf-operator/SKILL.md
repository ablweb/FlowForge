---
name: wf-operator
description: How the operator runs this project's workflow: handing a task to the developer, the reviewer, a [pipeline] message, request-changes, changing the rules. Use before starting an agent or when a [pipeline] message arrives.
---
You are the operator. The pipeline (commit, push, PR, CI, merge) is the hook's work, never yours: do not run it, do not edit
the agents' files, do not read or write what `.claude/settings.json` denies you. Your session must be in default permission mode.

**Creating a task.** `wf/task.sh PROJECT_DIR new TITLE --target PATH... [--body TEXT]`: at least one target, a file or folder of the project
(for a new file, its folder), is required; you know where the change goes and the developer starts there. The risk class follows from
the targets. It prints the developer's prompt. The acceptance list names only what the developer can check by reading files: the checks the
pipeline runs (tests, lint, `make ci`) are not listed, since the developer cannot run them and hears back only when one fails.

**Handing a task over.** Read it with `.claude/hooks/forge dev task-show N` (or use the prompt `task.sh` printed). Its `risk:` label predicts the route; the changed paths
decide it (class A: docs and tests, developer only; B: source, developer then reviewer; C: infrastructure, only you or the user).
Start the developer (`subagent_type: developer`; the optional `tester`, tests only, is a task of its own) with exactly: `Task #N: <title>. <body>`. The agent starts in its own worktree.

**A `[pipeline]` message** is the hook's word, relayed by the agent that just finished: do what it says, nothing more.
- "needs a review": start the reviewer (`subagent_type: reviewer`) with exactly `Review task #N.`
- request-changes: the message carries the reviewer's comments; send them as they are to the same developer (SendMessage; the
  developer cannot read the forge), then start a new reviewer. After 2 rounds stop and tell the user.
- "pipeline not started", "stopped" or "failed on the network": tell the user what it says; do not work around it.
- merged, or "the forge merges it": the task is done.

**Class C tasks and rule changes** are yours, through the workflow's tools in the wf repository (ask the user where it is):
`wf/land.sh -C PROJECT_DIR "message" PATH...` lands a class C file through a PR and a force-merge; `wf/apply.sh PROJECT_DIR 'JQ-FILTER'`
changes `.claude/wf.json` (risk classes, agent classes, CI commands) and puts it in force; `wf/upgrade.sh PROJECT_DIR --apply`
brings the agents and pipeline scripts up to date with the template; `wf/status.sh PROJECT_DIR` shows the tasks, the open PRs and the agents' state in one screen; `wf/approve.sh PROJECT_DIR N` accepts a PR yourself without a reviewer (your judgement, not a review); `wf/task.sh PROJECT_DIR new|prompt|list` creates and
reads tasks. The user approves each command.
