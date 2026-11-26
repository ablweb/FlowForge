# Findings

Terms are defined in [GLOSSARY.md](GLOSSARY.md).

Forgejo 16.0.7 (API reports `16.0.7+gitea-1.22.0`), runner 13.2.1, Mailpit v1.33.0, rootless podman 4.3.1.
Every item below was observed by `wf/env-check.sh` (rows `P*`, `G*`) or in a hand probe; the row id is given where
there is one. Re-run `wf/env-check.sh` to reproduce. Nothing here is taken from documentation.

## The 7 "to be tested" items

| # | Question | Result |
|---|---|---|
| 1 | Does `Closes owner/sample-tasks#N` in a PR body close the task in the other repo on merge? | **Yes** (P1). The PR body keyword is enough with squash merge; the close is attributed to the merging account (`bot-merge`), which has no access to the tasks repo, so the merger's permissions are not checked. Not tested: an author without write access to the tasks repo. |
| 2 | Does Forgejo read `.github/workflows` as well as `.forgejo/workflows`? | **Yes, but only as a fallback** (P2). Alone, `.github/workflows` runs. When `.forgejo/workflows` exists too, only that directory ran (the next commit showed the `.forgejo` workflow's context only). For the GitHub pass: one copy under `.github/workflows` works on both hosts as long as `.forgejo/workflows` does not exist; if it exists, it hides the other. |
| 3 | Do CODEOWNERS review requests block merge (with `block_on_official_review_requests`)? | **Yes for the honest flow** (S10 to S13). The request appears when the PR opens; merge answers 405 "There are official review requests" until that reviewer reviews; an approval from a different whitelisted reviewer does not clear it (S16). **Two gaps for class B**, see below (G1, G2); class C no longer depends on this mechanism (item 4). Syntax: Forgejo reads CODEOWNERS lines as **Go regexes**, not globs, so `wf/cfg.py` renders them from the risk globs; GitHub needs globs, so the GitHub pass needs a second renderer. |
| 4 | `protected_file_patterns` for a PR merge by a non-whitelisted user | **Hard deny for everyone** (P4, now the class C setup: S15 to S17). A PR touching a protected path gets 405 "Changed protected files" for `bot-merge` and for `operator`'s plain merge, even with CI green and both approvals. Only `operator` with `force_merge` gets through (200; it also overrides red CI). So it cannot express "human approval"; it expresses "agents never merge this, the human force-merges". **Enabled for class C** (`protected_file_classes: [C]`) because it ignores review requests, reviews and statuses, which are exactly what a Write token can fake (F1). A non-whitelisted user is refused earlier anyway (405 "User not allowed to merge PR", S06). |
| 5 | Does `merge_when_checks_succeed` scheduled by `bot-merge` still honour required approvals? | **Yes** (P5, P5b). Scheduled on a class B PR, the PR stayed open after CI went green because the review request was pending, and merged by itself a few seconds after `bot-review` approved. The system can schedule once at PR open and does not have to poll. |
| 6 | Which events does the Discord webhook type deliver? | **Discord type** (P6): `push`, `pull_request` (seen: opened, merged, review requested), `pull_request_approved` (approving review) and `pull_request_comment` (a comment review, seen once in a hand probe); **no Actions events**: `action_run_failure/recover/success` are accepted on the request but dropped from the stored hook. **Actions events exist only on generic hook types**: a `forgejo`-type hook delivered `action_run_failure` and `action_run_success` (P6b, S29); `action_run_recover` was not observed for a red-then-green push on the same PR branch. Not exercised: `pull_request_rejected`. So Discord notifications of CI results need a relay from the `/ci` hook (or a step in the workflow); `wf.yml` already has that second hook. Payload shape: `embeds[0].title` = `[owner/repo] Pull request merged: #N title`, `embeds[0].author.name` = the acting account (S25 relies on it for the force-merge). |
| 7 | Does the Actions failure email need only the instance mailer, or per-user settings too? | **Instance mailer plus `enable-email-notifications: true` in the workflow; no per-user setting needed** (P7, P7b). With default user settings the failed run mailed the account that triggered it (`bot-dev`, subject `Workflow <title> failed in repository ...`); an identical failing workflow without the flag sent nothing. The account settings page shows no Actions-specific preference (the generic email preference was not varied). Consequence: `operator` does not get failure mail for runs triggered by `bot-dev`. |

## Other results that change the design

- **Force-merge conflicts with `apply_to_admins`.** With `apply_to_admins: true` nobody can force-merge, not even the
  owner (405 "Not all required status checks successful", S24 before the change). With `false` the repo admin
  `operator` can (S24) and `bot-merge` cannot (S23). The cost is small: the owner still cannot push to `main` directly
  (G4), the bots are Write collaborators and stay bound. `wf.yml` has `apply_to_admins: false`.
- **The API merge ignores `default_delete_branch_after_merge`.** The head branch stays unless the caller sends
  `delete_branch_after_merge: true` (S09 sends it; a call without it left the branch in a hand probe).
- **Discord hooks cannot be created through the API.** They are created without the `meta` the delivery needs, and
  every delivery then fails ("readObjectStart" in the Forgejo log). `bootstrap.sh` creates them through the owner's
  web form and then sets events and URL by API. Forgejo 16 has no CSRF token in that form. For other hook types the
  API drops `action_run_*` events on PATCH, so bootstrap recreates the hook when its events differ.
- **Status context** that CI posts: `ci / ci (pull_request)` (workflow name / job name (event)).
- **Collaborators are repo-wide on user-owned repos.** `bot-dev` needs Write on `sample-tasks` for labels, which also
  allows branches there (`main` is push-whitelisted to `operator`). Issues-only access needs an organisation with
  team unit permissions.
- **`forgejo-runner exec` under rootless podman** needs `--container-daemon-socket -`, otherwise it tries to mount the
  socket into the job container and fails. `validate` and `exec` both pass on the sample workflow (E13, E14).
- `actions/checkout@v4` is resolved from `data.forgejo.org` on the first run (network needed once, then cached in
  `.wf/run/runner`).
- **`protected_file_patterns` on a branch pattern is unusable for agent branches.** A rule on `agent/**` with the class C
  patterns rejects every new branch of that pattern, even a docs-only one ("protected from changing file
  .forgejo/workflows/ci.yml"), and creating the branch through the API answers 500: for a new branch Forgejo checks the whole
  tree, which always contains a class C file (hand probe, not in env-check). So the push-side rule lives in `wf/forge dev
  push` (T9), which diffs against a fresh `main` and names the offending files; the server enforces the merge side (F1).
- **Who changes class C files:** the operator or the human, never an agent (decision by the user). Agents leave `risk:C`
  tasks alone (benchmark task 5 is an operator task, seeded to measure operator touches). The operator pushes a branch
  as `operator` and force-merges it. In phase 2 the agent's settings also deny edits to those paths; `wf/cfg.py
  classify PATH...` prints the class of a path for that and for any hook.
- `block_on_outdated_branch` is set; env-check always branches from the latest `main`, so it never exercises it.
- **A review request made per PR is a hold of its own (R1 to R3).** The PR author (`bot-dev`) can ask `bot-review` or `operator` for a review of any
  PR, class A included. The forge answers 405 "There are official review requests" until that reviewer reviews; a merge scheduled before the request waits
  and fires after the review; the operator's own approval releases a request for the operator without a force-merge; with both requested, one approval is
  not enough. This replaced the standing class B approver as the default: a task the operator will not have reviewed is never held, so nothing needs waiving.

## Gaps: what Forgejo does not enforce, and how each is closed

Forgejo has no setting for these. Its smallest token scope that can push (`write:repository`) can also remove review
requests, post a review of any type and post commit statuses, and a status carries no proof of who made it except its
`creator` field. Closing them is therefore two things: use the server where it can express the rule (class C), and do not
give agents a raw token (everything else).

| Id | Gap (probe, raw Write token) | Class C | Class B and A |
|---|---|---|---|
| G1 | the PR author removes the CODEOWNERS review request, then `bot-merge` merges with no review | **closed on the server**: protected files ignore requests (F1); agents cannot even push such a branch through `wf/forge` (T9) | closed by capability: `wf/forge` has no verb to edit review requests (T7); the token itself must be unreachable, which only the harness can guarantee (phase 2) |
| G2 | a `COMMENT`-only review clears the request, so "reviewed" is not "approved" | **closed on the server** (F1: a comment review does not help) | closed by capability: `wf/forge review` offers only `approve` and `request-changes`, both with comments (T4 to T7). A review is bound to the head SHA that was read and is refused if the PR moved |
| G3 | a Write token posts the required `ci / ci (pull_request)` status itself, and a red PR merges | **closed on the server** (F1: forged green CI does not help) | closed by capability: no status verb (T7). If it happens anyway it is detectable: statuses from the runner have `creator: null`, a forged one names the account (G3 row), so a system merge step can refuse it with one `jq` line |
| G4 | (not a gap) `operator` pushing to `main` directly | refused: `enable_push: false` applies to the owner as well | same |

What is verified here and what is not: the server side and the tool are verified (F1, S15 to S17, T1 to T8). That an
agent cannot get around the tool needs the harness configuration of phase 2 and a test of it as the first step there:
the agent must fail to read `.wf/run/*`, fail to reach `localhost:3100` from the sandbox, and have no way to call `forge`
(shown for the first attempt; to be shown again for worktree subagents, W03 and W06).

## Verified environment facts

- Class A auto-merges via `bot-merge` when CI is green (S07), class B only after `bot-review` approves (S12, S13), class C
  only by `operator`'s force-merge, whatever the bots do (S15 to S17, F1). Red CI blocks merge (S19) and a fix push turns it
  green (S20, S21). `operator` force-merges a PR whose CI is still pending and the webhook log shows the merge with
  `operator` as sender (S24, S25). `bot-dev` cannot push to `main` (S02) or merge (S06).
- A skipped job counts as a pass for a required status: a CI file with a job `ci` that only has `needs: [a, b]` reports `ci / ci (pull_request)` = skipped when `a` fails, and the forge merged that red PR (200). With `if: ${{ always() }}` and a step that tests `needs.<job>.result` the job reports failure and the merge is refused (405, "Not all required status checks successful"); all green merges. The combined status is failure in both cases. Measured 2026-11-14 with a scratch repository and two component jobs.
- The forge's merge and branch update ignore a `merge=union` attribute: two PRs that insert lines next to each other in one file conflict (409, "merge failed because of conflict"), measured 2026-11-14 with a scratch repository.
- Mail: review-request mail reaches Mailpit for `bot-review` and `operator` (S26, S27). Webhooks reach the stub (S28, S29).
- The agentForge dev instance (`forge-dev-*`, port 3000) was not touched (E03). The old repo directory was renamed to
  `../agentForge.old` at the user's request; its git worktrees were repaired with `git worktree repair`.

## Known flakes

- One of six full runs failed S24/S25 (the owner's force-merge answered 405 once, reason not captured, the same scenario
  passed 3 of 3 in isolation and in every other run). S24 now retries three times and prints the reason on failure.
- One G2 probe answered "Not all required status checks successful" right after CI finished, so it did not show the
  merge. The combined status is summarised asynchronously (as for G3); the G2 probe has no retry yet and passed in the
  runs before and after.
- One F1 probe (class C, forged green CI) answered "Not all required status checks successful" instead of "Changed protected files", the same late
  summary of the combined status; the next full run passed.

The last full run is saved in `docs/data/env-check-last.txt` (76 rows, 0 failed).

## GitHub (spike of 2026-11-20 on a throwaway public repository, and the `github` check group)

- A required check can be pinned in the ruleset to the App that makes it (`integration_id`); a commit status with the same name did not release the PR (the check was in progress then).
- Code owner review is enforced with 0 required approvals; the owner's approval releases the PR. The repository's admin role on the bypass list lets the operator merge class C (a personal repository).
- `update-branch` by an App moves the head (202, then a moment), keeps auto-merge, and the new head runs CI again and needs its own `wf/review`: checks belong to a commit.
- A red component with the job `ci` that runs always (`needs` and `if: always()`) held the PR and its failing job's log was reachable.
- A container job on GitHub's runner fails git with "dubious ownership" until the workspace is trusted (`git config --global --add safe.directory "$PWD"`).
- A read of the check runs right after a write missed the check (seen once), and a read that fails is not "no check": the host treats it as an error, writes one `wf/review` run per commit and waits until it is readable.
- On the machine of these runs about one connection in five to `api.github.com` failed (9 of 40 one after the other, 18 of 48 six at once; a connection that works takes 0.02 to 0.24 s). The host retries, the group counts the calls that still failed and does not run when fewer than 12 of 20 connections are made. Run times of the group: 20 to 44 minutes, by the state of the connection.

## Ontology guardrail (spike of 2026-11-26, scratchpad only)

Question: can a rule about the code's structure be checked from the architecture model and reported like a failed check? `pyshacl` 0.40.2 (`rdflib` 7.6.0, `owlrl` 7.6.2, no reasoning), a 49 MB virtual environment, on the model of the sample project (4 components, 2 imports) turned into a graph by a short converter, plus a declaration (code tiers `core` and `interface`; `docs/usage.md` describes `cli.py`). The files were rewritten once after the scratchpad was lost; this is the second run.

| Case | Result |
|---|---|
| the graph as it is | conforms |
| `text.py` (tier `core`) imports `cli.py` (tier `interface`), `__init__.py` imports `text.py` | 2 violations: `text.py` directly, `__init__.py` through `text.py` |
| a component with no tier | 1 violation: the component has no tier |
| `text.py` changed, `docs/usage.md` not (`cli.py` imports `text.py`) | 1 violation: the doc names `text.py` |
| the same change, the doc changed too | conforms |

- **SHACL-SPARQL works in `pyshacl`.** Imports followed through any number of steps (`imports+`) and "unless this doc changed" (`FILTER NOT EXISTS`) both ran as written; each message names the file. A check takes 57 to 81 ms, a whole process 0.35 to 0.37 s.
- **Only the components and their imports are automatic.** Tiers, doc links and the changed files are hand-written declarations; the graph has no file path per component (the model has the file name only), so the converter matches by name. Not built: a class C declaration file, the converter in the hook, the check in the pipeline and in `ci`.
- **The need is one case.** Run 11's stale `docs/usage.md` is the only measured miss; no run produced a forbidden import. A plain script over the model's import lines may do the same with no new dependency (not tried).
- **Not kept**: the spike's files are in the session's scratchpad, not in the repository.
