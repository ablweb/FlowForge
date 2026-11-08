#!/bin/bash
# Operator tool: lands files of sample-app/ with the template mounted on it (as bootstrap pushes it) into operator/sample-app as a
# PR from the operator account, force-merged once CI is green. This is the one way class C files (CI, ownership, Makefile,
# scripts, .claude, CLAUDE.md, .gitignore) change.
#   land.sh [--closes TASK] "commit message" path...     paths are relative to the project; a path missing there is removed
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
APP=operator/sample-app TASKS=operator/sample-tasks
closes=; if [ "${1:-}" = --closes ]; then closes=$2; shift 2; fi
msg=${1:?commit message}; shift; [ $# -gt 0 ] || { say "land.sh: give at least one path"; exit 2; }
t=$(mktemp -d "$STATE/land.XXXXXX"); trap 'rm -f "$BODY"; rm -rf "$t"' EXIT
mkdir "$t/src" && mounted_copy "$WF_ROOT/sample-app" "$t/src" "$APP" "$TASKS" || { say "land.sh: mounting the template failed"; exit 1; }
git_as operator clone -q "$BASE/$APP.git" "$t/r"
git -C "$t/r" config user.name operator; git -C "$t/r" config user.email "operator@$EMAIL_DOMAIN"
branch=ops/$(date +%s); git -C "$t/r" checkout -q -b "$branch"
for p in "$@"; do
  if [ -e "$t/src/$p" ]; then rm -rf "${t:?}/r/$p"; mkdir -p "$(dirname "$t/r/$p")"; cp -a "$t/src/$p" "$t/r/$p"
  else git -C "$t/r" rm -rq --ignore-unmatch -- "$p"; fi
done
git -C "$t/r" add -A
git -C "$t/r" diff --cached --quiet && { say "land.sh: nothing to land"; exit 0; }
git -C "$t/r" commit -q -m "$msg"; git_as operator -C "$t/r" push -q origin "$branch" 2>/dev/null
body=$msg; [ -z "$closes" ] || body+=$'\n\n'"Closes $TASKS#$closes"
n=$(api operator POST "/repos/$APP/pulls" "$(jq -nc --arg h "$branch" --arg t "$msg" --arg b "$body" '{head: $h, base: "main", title: $t, body: $b}')" | jq -r .number)
sha=$(git -C "$t/r" rev-parse HEAD); s=none
for _ in $(seq 60); do
  s=$(api operator GET "/repos/$APP/commits/$sha/status" | jq -r 'if (.statuses | length) == 0 then "none" else .state end')
  case $s in success|failure|error) break;; esac; sleep 5
done
[ "$s" = success ] || { say "land.sh: PR #$n opened but CI is $s; not merging (merge it by hand if you accept that)"; exit 1; }
code=$(api_raw operator POST "/repos/$APP/pulls/$n/merge" '{"Do":"squash","force_merge":true,"delete_branch_after_merge":true}')
[ "$code" = 200 ] || { say "land.sh: merge of PR #$n answered $code: $(jq -r '.message // empty' "$BODY")"; exit 1; }
say "landed PR #$n (CI success): $msg"

