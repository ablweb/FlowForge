# Findings

Forgejo 16.0.7 (API reports `16.0.7+gitea-1.22.0`), runner 13.2.1, Mailpit v1.33.0, rootless podman 4.3.1.
Every item below was observed by `lab/env-check.sh` (rows `P*`, `G*`) or in a hand probe; the row id is given where
there is one. Re-run `lab/env-check.sh` to reproduce. Nothing here is taken from documentation.

## The 7 "to be tested" items

| # | Question | Result |
|---|---|---|
| 1 | Does `Closes owner/sample-tasks#N` in a PR body close the task in the other repo on merge? | **Yes** (P1). The PR body keyword is enough with squash merge; the close is attributed to the merging account (`bot-merge`), which has no access to the tasks repo, so the merger's permissions are not checked. Not tested: an author without write access to the tasks repo. |
| 2 | Does Forgejo read `.github/workflows` as well as `.forgejo/workflows`? | **Yes, but only as a fallback** (P2). Alone, `.github/workflows` runs. When `.forgejo/workflows` exists too, only that directory ran (the next commit showed the `.forgejo` workflow's context only). For the GitHub pass: one copy under `.github/workflows` works on both hosts as long as `.forgejo/workflows` does not exist; if it exists, it hides the other. |
| 3 | Do CODEOWNERS review requests block merge (with `block_on_official_review_requests`)? | **Yes for the honest flow** (S10 to S17). The request appears when the PR opens; merge answers 405 "There are official review requests" until that reviewer reviews; an approval from a different whitelisted reviewer does not clear it (S16). **Two gaps**, see below (G1, G2). Syntax: Forgejo reads CODEOWNERS lines as **Go regexes**, not globs, so `lab/cfg.py` renders them from the risk globs; GitHub needs globs, so the GitHub pass needs a second renderer. |
| 4 | `protected_file_patterns` for a PR merge by a non-whitelisted user | **Hard deny for everyone** (P4). With the patterns set and CI green plus lab-owner's approval, `bot-merge` and `lab-owner` both get 405 "Changed protected files". Only `lab-owner` with `force_merge` got through (200; it also overrides red CI). So it cannot express "human approval"; it can only mean "agents never merge this, a human force-merges". Not enabled (`protected_file_classes: []` in `lab.yml`). A non-whitelisted user is refused earlier anyway (405 "User not allowed to merge PR", S06). |
| 5 | Does `merge_when_checks_succeed` scheduled by `bot-merge` still honour required approvals? | **Yes** (P5, P5b). Scheduled on a class B PR, the PR stayed open after CI went green because the review request was pending, and merged by itself a few seconds after `bot-review` approved. The system can schedule once at PR open and does not have to poll. |
| 6 | Which events does the Discord webhook type deliver? | **Discord type** (P6): `push`, `pull_request` (seen: opened, merged, review requested), `pull_request_approved` (approving review) and `pull_request_comment` (a comment review, seen once in a hand probe); **no Actions events**: `action_run_failure/recover/success` are accepted on the request but dropped from the stored hook. **Actions events exist only on generic hook types**: a `forgejo`-type hook delivered `action_run_failure` and `action_run_success` (P6b, S29); `action_run_recover` was not observed for a red-then-green push on the same PR branch. Not exercised: `pull_request_rejected`. So Discord notifications of CI results need a relay from the `/ci` hook (or a step in the workflow); `lab.yml` already has that second hook. Payload shape: `embeds[0].title` = `[owner/repo] Pull request merged: #N title`, `embeds[0].author.name` = the acting account (S25 relies on it for the force-merge). |
| 7 | Does the Actions failure email need only the instance mailer, or per-user settings too? | **Instance mailer plus `enable-email-notifications: true` in the workflow; no per-user setting needed** (P7, P7b). With default user settings the failed run mailed the account that triggered it (`bot-dev`, subject `Workflow <title> failed in repository ...`); an identical failing workflow without the flag sent nothing. The account settings page shows no Actions-specific preference (the generic email preference was not varied). Consequence: `lab-owner` does not get failure mail for runs triggered by `bot-dev`. |

## Other results that change the design

- **Force-merge conflicts with `apply_to_admins`.** With `apply_to_admins: true` nobody can force-merge, not even the
  owner (405 "Not all required status checks successful", S24 before the change). With `false` the repo admin
  `lab-owner` can (S24) and `bot-merge` cannot (S23). The cost is small: the owner still cannot push to `main` directly
  (G4), the bots are Write collaborators and stay bound. `lab.yml` has `apply_to_admins: false`.
- **The API merge ignores `default_delete_branch_after_merge`.** The head branch stays unless the caller sends
  `delete_branch_after_merge: true` (S09 sends it; a call without it left the branch in a hand probe).
- **Discord hooks cannot be created through the API.** They are created without the `meta` the delivery needs, and
  every delivery then fails ("readObjectStart" in the Forgejo log). `bootstrap.sh` creates them through the owner's
  web form and then sets events and URL by API. Forgejo 16 has no CSRF token in that form. For other hook types the
  API drops `action_run_*` events on PATCH, so bootstrap recreates the hook when its events differ.
- **Status context** that CI posts: `ci / ci (pull_request)` (workflow name / job name (event)).
- **Collaborators are repo-wide on user-owned repos.** `bot-dev` needs Write on `sample-tasks` for labels, which also
  allows branches there (`main` is push-whitelisted to `lab-owner`). Issues-only access needs an organisation with
  team unit permissions.
- **`forgejo-runner exec` under rootless podman** needs `--container-daemon-socket -`, otherwise it tries to mount the
  socket into the job container and fails. `validate` and `exec` both pass on the sample workflow (E13, E14).
- `actions/checkout@v4` is resolved from `data.forgejo.org` on the first run (network needed once, then cached in
  `.lab/run/runner`).
- `block_on_outdated_branch` is set; env-check always branches from the latest `main`, so it never exercises it.

## Gaps: what Forgejo does not enforce on its own

These are probes that came out as "possible"; the honest flow works, a misbehaving author does not hit a wall.

| Id | Gap | Evidence | Mitigation to carry into the next phases |
|---|---|---|---|
| G1 | The PR author (Write) can delete the CODEOWNERS review request; then `bot-merge` merges a class B or C PR with no review | env-check G1 merged | The merge step (system, not agent) recomputes the class from the changed paths and requires an `APPROVED` review from the class approver on the head commit before it merges. Keep agent tokens out of reach of the API (permissions/sandbox on the Claude side). GitHub's code-owner rule does not have this hole. |
| G2 | A `COMMENT`-only review clears the request, so "reviewed" is not "approved" | env-check G2 merged | Same check as above: look for `APPROVED`, not for the absence of a request. |
| G3 | A Write token can post the required `ci / ci (pull_request)` status itself | env-check G3: status POST answered 201 | Same: agents must not hold a token with `write:repository` in reach of the API; the system merge step re-reads the run result. The probe retries because the combined status is summarised asynchronously, and one run showed the merge refused on the first try. |

## Verified environment facts

- Class A auto-merges via `bot-merge` when CI is green (S07), class B only after `bot-review` approves (S12, S13), class C
  only after `lab-owner` approves, even for `bot-merge` (S15 to S17). Red CI blocks merge (S19) and a fix push turns it
  green (S20, S21). `lab-owner` force-merges a PR whose CI is still pending and the webhook log shows the merge with
  `lab-owner` as sender (S24, S25). `bot-dev` cannot push to `main` (S02) or merge (S06).
- Mail: review-request mail reaches Mailpit for `bot-review` and `lab-owner` (S26, S27). Webhooks reach the stub (S28, S29).
- The agentForge dev instance (`forge-dev-*`, port 3000) was not touched (E03). The old repo directory was renamed to
  `../agentForge.old` at the user's request; its git worktrees were repaired with `git worktree repair`.

## Known flake

One of six full `env-check` runs failed S24/S25 (the owner's force-merge answered 405 once, reason not captured, the same
scenario passed 3 of 3 in isolation and in every other run). S24 now retries three times and prints the reason on failure.
The last full run is saved in `docs/env-check-last.txt` (58 rows, 0 failed).
