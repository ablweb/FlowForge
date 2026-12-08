#!/bin/bash
# setup.sh PROJECT_DIR: the Forgejo side of a mounted project (install.sh runs it). The project must be on the forge with a main (wf/forgejo.sh repo makes the empty repository, the user pushes the
# project: a protected main refuses a first push). It makes the project's tasks repository, sets the settings, collaborators, labels and webhooks of both repositories and the protection of
# the app's main, with the project's own class C as protected files, and makes PROJECT_DIR the operator's checkout of the forge (origin is the forge, fetched with the operator's token from the
# state folder). It adds, commits and pushes nothing; the mounted files reach main through the wf/land.sh command it prints. Safe to rerun.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/bootstrap.sh"
proj=$(cd "${1:?project directory}" && pwd); c=$proj/.claude/wf.json
[ -f "$c" ] || { say "setup.sh: $proj is not mounted (run install.sh first)"; exit 2; }
cfg check "$proj" >&2 || { say "setup.sh: fix .claude/wf.json first"; exit 2; }
app=$(jq -r .app "$c"); tasks=$(jq -r '.tasks // empty' "$c"); owner=$(jqc .repos.app.owner)   # (a project of the ci profile has no tasks repository)
[ "${app%%/*}" = "$owner" ] && { [ -z "$tasks" ] || [ "${tasks%%/*}" = "$(jqc .repos.tasks.owner)" ]; } || { say "setup.sh: the repositories must belong to $owner (the profiles' owner)"; exit 2; }
curl -fsS "$BASE/api/healthz" >/dev/null 2>&1 && [ -f "$STATE/operator.env" ] || { say "setup.sh: the local Forgejo is not up: run wf/forgejo.sh repo $proj $app first"; exit 2; }
for _ in 1 2 3 4 5; do [ "$(api_raw wf-admin GET "/repos/$app/branches/main")" = 200 ] && break; sleep 1; done   # a main pushed a moment ago takes a second to show
[ "$(api_raw wf-admin GET "/repos/$app/branches/main")" = 200 ] || { say "setup.sh: $app has no main: wf/forgejo.sh repo $proj $app, then git -C $proj push origin HEAD:main"; exit 2; }
PROJECT_DIR=$proj provision_repo "${app#*/}" app && say "repo $app ready"
[ -z "$tasks" ] || { provision_repo "${tasks#*/}" tasks && say "repo $tasks ready"; }
forge_checkout "$proj" "$app"   # origin = the forge, fetchable: Claude Code cuts the agents' worktrees from origin's main
say "$app$([ -n "$tasks" ] && echo " and $tasks") ready on the forge. Last step, land the mounted files: $(land_command "$proj")"
