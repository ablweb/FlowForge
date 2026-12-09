#!/bin/bash
# setup.sh PROJECT_DIR: the Forgejo side of a project mounted with --host forgejo (install.sh runs it). The repositories (the project's and, for the agents, its tasks, named in .claude/wf.json)
# are the user's to create: they exist on the Forgejo of .forge.base, the project is on it with a main (a protected main refuses a first push), and the state folder holds one token file
# <account>.hdr, the line `Authorization: token TOKEN`, for operator (the owner of both repositories) and, for the agents, bot-dev, bot-review and bot-merge (accounts of that Forgejo). It
# sets the collaborators, the settings, the labels and the protection of the app's main, with the project's own class C as protected files, as the operator, and makes PROJECT_DIR the operator's
# checkout of the forge (origin is the forge, fetched with the operator's token at fetch time). It adds, commits and pushes nothing; the mounted files reach main through the wf/land.sh command it prints. Safe to rerun.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/forgejo-rules.sh"
proj=$(cd "${1:?project directory}" && pwd); c=$proj/.claude/wf.json
die() { say "setup.sh: $*"; exit 2; }
[ -f "$c" ] || die "$proj is not mounted (run install.sh first)"
[ "$(jq -r '.forge.host // "forgejo"' "$c")" = forgejo ] || die "the project is not mounted with --host forgejo"
cfg check "$proj" >&2 || die "fix .claude/wf.json first"
app=$(jq -r .app "$c"); tasks=$(jq -r '.tasks // empty' "$c"); BASE=$(jq -r .forge.base "$c"); BOTS=1; [ -n "$tasks" ] || BOTS=0; export BOTS
for u in operator $([ "$BOTS" = 1 ] && echo bot-dev bot-review bot-merge); do [ -s "$(hdr "$u")" ] || die "missing $(hdr "$u"): the token of the account $u, as the line 'Authorization: token TOKEN'"; done
[ "$(api_raw operator GET /user)" = 200 ] || die "the operator's token is refused by $BASE"
for r in "$app" ${tasks:+"$tasks"}; do [ "$(api_raw operator GET "/repos/$r")" = 200 ] || die "cannot read $r on $BASE with the operator's token: create the repository (empty is fine, private for the tasks) as the operator"; done
for _ in 1 2 3 4 5; do [ "$(api_raw operator GET "/repos/$app/branches/main")" = 200 ] && break; sleep 1; done   # a main pushed a moment ago takes a second to show
[ "$(api_raw operator GET "/repos/$app/branches/main")" = 200 ] || die "$app has no main: push the project first (git -C $proj push origin HEAD:main)"
PROJECT_DIR=$proj rules_apply operator app "${app%%/*}" "${app#*/}" && say "repo $app ready"
[ -z "$tasks" ] || { rules_apply operator tasks "${tasks%%/*}" "${tasks#*/}" && say "repo $tasks ready"; }
forge_checkout "$proj" "$app"   # origin = the forge, fetchable: Claude Code cuts the agents' worktrees from origin's main
say "$app$([ -n "$tasks" ] && echo " and $tasks") ready on the forge. Last step, land the mounted files: $(land_command "$proj")"
