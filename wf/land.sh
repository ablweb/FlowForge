#!/bin/bash
# Operator tool: lands files of a project into its forge repository as a PR from the operator account, force-merged once CI is
# green. This is the one way class C files (CI, ownership, Makefile, scripts, .claude, CLAUDE.md, .gitignore) change.
#   land.sh [-C PROJECT_DIR] [--closes TASK] "commit message" path...
# The files come from PROJECT_DIR's working tree (its .claude/wf.json names the repositories); without -C, from sample-app/ with the
# template mounted on it (as bootstrap pushes it). Paths are relative to the project; a path missing there is removed.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
src=; if [ "${1:-}" = -C ]; then src=$(cd "$2" && pwd); shift 2; fi
closes=; if [ "${1:-}" = --closes ]; then closes=$2; shift 2; fi
msg=${1:?commit message}; shift; [ $# -gt 0 ] || { say "land.sh: give at least one path"; exit 2; }
t=$(mktemp -d "$STATE/land.XXXXXX"); trap 'rm -f "$BODY"; rm -rf "$t"' EXIT
if [ -z "$src" ]; then
  src=$t/src; owner=$(cfg get repos.app.owner)
  mkdir "$src" && mounted_copy "$WF_ROOT/$(cfg get sample.app_content)" "$src" "$owner/$(cfg get sample.app)" "$owner/$(cfg get sample.tasks)" ||
    { say "land.sh: mounting the template failed"; exit 1; }
fi
APP=$(jq -r .app "$src/.claude/wf.json") TASKS=$(jq -r .tasks "$src/.claude/wf.json"); forge=$src/.claude/hooks/forge
"$forge" operator git clone -q "$("$forge" operator repo-url)" "$t/r"
git -C "$t/r" config user.name operator; git -C "$t/r" config user.email "operator@$EMAIL_DOMAIN"
branch=ops/$(date +%s); git -C "$t/r" checkout -q -b "$branch"
for p in "$@"; do
  if [ -e "$src/$p" ]; then rm -rf "${t:?}/r/$p"; mkdir -p "$(dirname "$t/r/$p")"; cp -a "$src/$p" "$t/r/$p"
  else git -C "$t/r" rm -rq --ignore-unmatch -- "$p"; fi
done
git -C "$t/r" add -A
git -C "$t/r" diff --cached --quiet && { say "land.sh: nothing to land"; exit 0; }
git -C "$t/r" commit -q -m "$msg"; "$forge" operator git -C "$t/r" push -q origin "$branch" 2>/dev/null
body=$msg; [ -z "$closes" ] || body+=$'\n\n'"Closes $TASKS#$closes"
n=$("$forge" operator pr-create "$branch" "$msg" "$body") || exit 1
sha=$(git -C "$t/r" rev-parse HEAD); s=none
for _ in $(seq 60); do
  s=$("$forge" operator ci-state "$sha")
  case $s in success|failure|error) break;; esac; sleep 5
done
[ "$s" = success ] || { say "land.sh: PR #$n opened but CI is $s; not merging (merge it by hand if you accept that)"; exit 1; }
"$forge" operator merge "$n" --force || { say "land.sh: PR #$n is not merged"; exit 1; }
say "landed PR #$n (CI success): $msg"

