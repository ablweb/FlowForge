#!/bin/bash
# github-setup.sh PROJECT_DIR: puts a project mounted with --host github on GitHub. The two repositories (the project's and its tasks, named in .claude/wf.json)
# must exist, empty is fine (a repository is the user's to create); the credentials are in the state folder, in github/: operator.token (a fine-grained token of
# the user's account, both repositories: Administration, Contents, Pull requests, Issues, Workflows, Actions and Checks) and, for each of the Apps wf-dev
# (Contents, Pull requests, Issues, Actions read, Checks read) and wf-review (Pull requests, Checks write, Contents read): <dev|review>.app (APP_ID and INST_ID
# lines, the installation of the App on both repositories) and <dev|review>.pem. It sets the project's repository (squash only, auto-merge, a ruleset for main: a
# pull request, code owner review, the checks `ci` and `wf/review` each pinned to the App that makes it, a branch up to date, the operator on the bypass list), the
# tasks repository (issues, the labels of wf.yml), and pushes the project's history to main when the repository is empty. Safe to rerun. A repository of a free
# private account enforces no ruleset: the repository must be public or the account on a paid plan.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); c=$proj/.claude/wf.json
[ -f "$c" ] || { say "github-setup.sh: $proj is not mounted (run wf/mount.sh --host github first)"; exit 2; }
[ "$(jq -r '.forge.host // "forgejo"' "$c")" = github ] || { say "github-setup.sh: the project is not mounted with --host github"; exit 2; }
cfg check "$proj" >&2 || { say "github-setup.sh: fix .claude/wf.json first"; exit 2; }
[ -z "$(git -C "$proj" status --porcelain -- .claude CLAUDE.md CODEOWNERS .github .gitignore)" ] || { say "github-setup.sh: commit the mounted files first"; exit 2; }
app=$(jq -r .app "$c"); tasks=$(jq -r '.tasks // empty' "$c"); forge=$proj/.claude/hooks/forge; profile=$(jq -r '.profile // "agents"' "$c")   # the ci profile has no tasks repository and no Apps: the operator's token and the ruleset
die() { say "github-setup.sh: $*"; exit 2; }; num() { :; }
APP=$app TASKS=$tasks U=operator; . "$HOOKS/host-github.sh"   # the GitHub client of the forge tool: api, the tokens
for f in operator.token $([ "$profile" = agents ] && echo dev.app dev.pem review.app review.pem); do [ -s "$GH/$f" ] || die "missing $GH/$f (see the header of this script)"; done
review_app=; [ "$profile" != agents ] || { . "$GH/review.app"; review_app=$APP_ID; }
for r in "$app" ${tasks:+"$tasks"}; do api operator GET "/repos/$r" >/dev/null 2>&1 || die "cannot read $r with the operator token: create the repository (empty is fine) and give the token access"; done
if [ "$profile" = agents ]; then
  for r in "$app" "$tasks"; do api bot-dev GET "/repos/$r" >/dev/null 2>&1 || say "WARNING: the wf-dev App cannot see $r: install it on the repository"; done
  api bot-review GET "/repos/$app" >/dev/null 2>&1 || say "WARNING: the wf-review App cannot see $app: install it on the repository"
fi

private=$(api operator GET "/repos/$app" | jq -r .private)
api operator PATCH "/repos/$app" '{"has_issues": false, "has_wiki": false, "has_projects": false, "allow_auto_merge": true, "delete_branch_on_merge": true, "allow_squash_merge": true, "allow_merge_commit": false, "allow_rebase_merge": false}' >/dev/null
if [ -n "$tasks" ]; then
  [ "$(api operator GET "/repos/$tasks" | jq -r .has_issues)" = true ] || api operator PATCH "/repos/$tasks" '{"has_issues": true}' >/dev/null   # (changing the repository needs the Administration permission; issues on needs nothing more)
  labels=$(api operator GET "/repos/$tasks/labels?per_page=100")
  while read -r l; do
    jq -e --arg n "$(jq -r .name <<<"$l")" 'any(.[]; .name == $n)' <<<"$labels" >/dev/null || api operator POST "/repos/$tasks/labels" "$l" >/dev/null
  done < <(cfg get repos.tasks.labels | jq -c '.[]')
fi

url=https://github.com/$app.git   # the project's history is main, when the repository has none yet; origin is the repository, fetched with the operator's token
git -C "$proj" remote get-url origin >/dev/null 2>&1 || git -C "$proj" remote add origin "$url"
[ "$(git -C "$proj" remote get-url origin)" = "$url" ] || say "WARNING: origin of $proj is $(git -C "$proj" remote get-url origin), not $url: Claude Code cuts agent worktrees from origin's main"
git -C "$proj" config "credential.https://github.com.helper" "!f() { echo username=operator; echo password=\$(cat '$GH/operator.token'); }; f"
if [ "$(api operator GET "/repos/$app" | jq -r .size)" = 0 ] && ! api operator GET "/repos/$app/branches/main" >/dev/null 2>&1; then
  git -C "$proj" push -q origin HEAD:refs/heads/main && say "pushed the history of $proj to main"
fi

for id in $(api operator GET "/repos/$app/rulesets" | jq -r '.[] | select(.name == "wf-main") | .id'); do api operator DELETE "/repos/$app/rulesets/$id" >/dev/null; done
rules() { jq -nc --arg r "$review_app" --argjson b "$1" '{name: "wf-main", target: "branch", enforcement: "active",
  conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}}, bypass_actors: $b,
  rules: [{type: "deletion"}, {type: "non_fast_forward"},
    {type: "pull_request", parameters: {required_approving_review_count: 0, dismiss_stale_reviews_on_push: true, require_code_owner_review: true,
      require_last_push_approval: false, required_review_thread_resolution: false, allowed_merge_methods: ["squash"]}},
    {type: "required_status_checks", parameters: {strict_required_status_checks_policy: true, do_not_enforce_on_create: false,
      required_status_checks: ([{context: "ci", integration_id: 15368}] + (if $r != "" then [{context: "wf/review", integration_id: ($r | tonumber)}] else [] end))}}]}'; }
if api operator POST "/repos/$app/rulesets" "$(rules '[{"actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "always"}]')" >/dev/null 2>"$STATE/.gh-setup.err"; then say "ruleset wf-main set on $app (the operator may bypass it: wf/land.sh)"
# (only a refusal of the bypass list gives the ruleset without it: a failed connection does not)
elif grep -q -- '-> 422' "$STATE/.gh-setup.err" && api operator POST "/repos/$app/rulesets" "$(rules '[]')" >/dev/null 2>>"$STATE/.gh-setup.err"; then say "WARNING: ruleset wf-main set on $app WITHOUT a bypass list ($(sed -n 1p "$STATE/.gh-setup.err")): wf/land.sh cannot merge class C"
else die "no ruleset on $app: $(tail -n 1 "$STATE/.gh-setup.err")$([ "$private" = true ] && echo ' (a private repository needs a paid plan for rulesets: make it public or upgrade)')"; fi
rm -f "$STATE/.gh-setup.err"
if [ "$profile" = agents ]; then say "$app and $tasks are ready on GitHub. Open $proj in the Claude Code app (default permission mode) and hand tasks of $tasks to the agents"
else say "$app is ready on GitHub: its pull requests need ci and, for class C, the owner's review; a green one merges by itself when auto-merge is on"; fi
