#!/bin/bash
# setup.sh PROJECT_DIR: puts a mounted project on the forge. Its app repository (profile `app` of host-forgejo.yml: collaborators, settings,
# protection with the project's own class C as protected files, webhooks) is seeded with the project's history (its HEAD becomes
# main); its tasks repository gets the profile `tasks` (labels, milestones). Both are named in the project's .claude/wf.json. Safe to
# rerun: a repository that has content keeps it, the rules are set again. The accounts come from `make bootstrap`; the mounted files
# must be committed first, so main holds the workflow from its first commit. PROJECT_DIR becomes the operator's checkout of it
# (forge_checkout: origin is the forge, fetched with the operator's token from the state folder).
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/bootstrap.sh"
proj=$(cd "${1:?project directory}" && pwd); c=$proj/.claude/wf.json
[ -f "$c" ] || { say "setup.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
cfg check "$proj" >&2 || { say "setup.sh: fix .claude/wf.json first"; exit 2; }
app=$(jq -r .app "$c"); tasks=$(jq -r '.tasks // empty' "$c"); owner=$(jqc .repos.app.owner)   # (a project of the ci profile has no tasks repository)
[ "${app%%/*}" = "$owner" ] && { [ -z "$tasks" ] || [ "${tasks%%/*}" = "$(jqc .repos.tasks.owner)" ]; } || { say "setup.sh: the repositories must belong to $owner (the profiles' owner)"; exit 2; }
[ -z "$(git -C "$proj" status --porcelain -- .claude CLAUDE.md CODEOWNERS .forgejo .gitignore)" ] || { say "setup.sh: commit the mounted files first"; exit 2; }
PROJECT_DIR=$proj provision_repo "${app#*/}" app seed_push "$proj" && say "repo $app ready"
[ -z "$tasks" ] || provision_repo "${tasks#*/}" tasks && say "repo ${tasks:-(no tasks repository)} ready"
forge_checkout "$proj" "$app"   # origin = the forge, fetchable: Claude Code cuts the agents' worktrees from origin's main
if [ -n "$tasks" ]; then say "next: open $proj in the Claude Code app (default permission mode) and hand tasks of $tasks to the agents"; else say "next: open pull requests on $app; the CI and the owner's review of class C hold the merge"; fi
