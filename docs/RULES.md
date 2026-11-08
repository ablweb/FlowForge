# Rules

The rules of the project and what enforces each. Terms are in [GLOSSARY.md](GLOSSARY.md); parts are in [COMPONENTS.md](COMPONENTS.md).
"Forge" in the last column means Forgejo refuses the action by itself; "hook" means the pipeline hook; "sandbox" means Claude Code's sandbox.

## Who may do what

| # | Rule | Enforced by |
|---|---|---|
| 1 | Only the operator changes class C files. Agents never do. | sandbox and edit denials (main checkout), the forge tool refuses a class C push, forge protected files |
| 2 | Author, approver and merger are different accounts: `bot-dev` authors, `bot-review` approves, `bot-merge` merges. | account scopes, forge merge whitelist |
| 3 | Agents hold no credential and have no way to the forge. Only the pipeline hook talks to it. | sandbox (no network, tokens unreadable), no forge command given to agents |
| 4 | The operator is the main session's owner; the user can be the operator. How it is started is out of scope. | n/a |

## Risk classes

| # | Rule | Enforced by |
|---|---|---|
| 5 | **Class A** (`docs/**`, `tests/**`, `*.md`): no review; merges by itself when CI is green. | scheduled merge, forge |
| 6 | **Class B** (`src/**`): needs the reviewer's approval. | review request from `CODEOWNERS`, forge |
| 7 | **Class C** (`.forgejo/**`, `.github/**`, `.claude/**`, `CLAUDE.md`, `CODEOWNERS`, `Makefile`, `scripts/**`): the operator lands it with `land.sh` (PR, green CI, force-merge). | forge protected files |
| 8 | The highest class among a PR's changed files decides. | `cfg.py` classify, `CODEOWNERS` |
| 9 | The operator routes by the task's `risk:` label: A developer only, B developer then reviewer, C operator. | operator practice |

## The agent zone

| # | Rule | Enforced by |
|---|---|---|
| 10 | Each subagent works in its own worktree, one task each. | `isolation: worktree`; the hook acts only inside `.claude/worktrees/` |
| 11 | An agent sees only its project and the system's runtime (`/usr`, `/bin`, `/sbin`, `/lib`, `/lib64`, `/etc`, read-only); everything else is closed, no network. It writes only in its worktree. The file tools are refused outside the project. | sandbox (allow-list), `permissionMode: dontAsk` |
| 12 | Class C paths of the main checkout, `.git/config` and `.git/hooks` are read-only. | sandbox |
| 13 | The branch is `agent/t<N>` (`git switch -c agent/t<N>`, no start point); files are staged by name; agents never fetch, pull or push. | agent files, `CLAUDE.md`, hook feedback |
| 14 | A developer that finishes without a commit ships nothing. | hook |

## The pipeline

| # | Rule | Enforced by |
|---|---|---|
| 15 | When a developer finishes: sync onto `main` → `ci-fast` in the jail → push → open the PR once → schedule the merge → wait for CI (up to 600 s). | hook |
| 16 | A rebase conflict, a red `ci-fast`, a class C diff or a red CI goes back to the developer as feedback (the log included). A CI that failed on the network goes to the operator instead. | hook |
| 16b | While waiting for CI, an unapproved PR that falls behind `main` is updated; on green CI the hook merges now (the schedule is the fallback). | hook |
| 17 | After 3 feedback rounds the hook gives up and tells the operator. | hook |
| 18 | The PR title is the last commit's subject; the body is `Closes operator/sample-tasks#N`. | forge tool |
| 19 | `make ci-fast` in the hook runs in the jail: read-only filesystem, no network, no home folder. | `jail.sh` |

## Review

| # | Rule | Enforced by |
|---|---|---|
| 20 | Two verdicts only: approve or request changes, with comments. No comment-only review. | `REVIEW.md` format, forge tool verbs |
| 21 | `REVIEW.md` must be a regular file, not a link; line 1 `branch: agent/t<N>`, line 2 `verdict: …`. | hook |
| 22 | A review is bound to the head the reviewer read; a moved head is refused. | hook, forge tool |
| 23 | An approval first updates a PR that fell behind `main` (a new head would dismiss the approval). | hook |
| 24 | After request-changes the operator passes the comments to the same developer and starts a new reviewer. | operator practice |

## Merge (decided by the forge)

| # | Rule | Enforced by |
|---|---|---|
| 25 | No direct push to `main`, not even by the owner; squash merge only; the branch is deleted after the merge. | forge |
| 26 | A merge needs: CI `ci / ci (pull_request)` green, review requests answered, no rejected review, branch not outdated. | forge |
| 27 | A new commit dismisses earlier approvals. | forge |
| 28 | Only `operator` and `bot-merge` may merge; a class C PR only by `operator`'s force-merge. | forge |

## Secrets

| # | Rule | Enforced by |
|---|---|---|
| 29 | Access tokens live only in `.wf/run` (mode 700), never in git, never in a command line, never printed. | `lib.sh`, `.gitignore` |
| 30 | The pipeline pushes from a clean temporary repository, so an agent's own git settings never see a token. | forge tool |

## Measurement

| # | Rule | Enforced by |
|---|---|---|
| 31 | Benchmarks use the same six tasks, the same model and a freshly recreated `sample-app` and `sample-tasks`. | `phase2-check.sh bench` |
| 32 | Benchmarks compare the agents only (the operator and the test driver are excluded); tokens come from Claude Code's usage records; cost is tokens times the model's prices (one model per comparison); touches are counted as defined in the glossary. | `docs/data/benchmarks.xml` |

## Scope and writing

| # | Rule | Enforced by |
|---|---|---|
| 33 | In scope: the CI/CD pipeline integrated with Forgejo, driven by Claude Code's native features. Out of scope for now: Agent SDK dispatcher, UI, automated Structurizr DSL, minimal/full packages, a GitHub host, containers for agents. | user decision |
| 34 | Keep it simple and lean; no new mechanism without a measured need. | user decision |
| 35 | Docs use only terms defined in the glossary; a new term is added there first. | review of docs |
| 36 | A committed file holds no machine path: the hook is found through `WF_HOME`, set with the forge repository names in the uncommitted `.claude/settings.local.json`. | `mount.sh`, `cfg.py` |
