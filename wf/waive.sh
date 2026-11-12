#!/bin/bash
# waive.sh PROJECT_DIR N: the operator waives the pending review request of pull request N (no reviewer agent will review it), then wakes the
# pipeline if it needs waking: a branch that fell behind main is updated first (a new head could bring the request back), then the merge is
# made now when CI is already green, or scheduled again otherwise (a schedule made after CI finished never fires). Only the review request
# goes: CI, an up-to-date branch and every other merge rule still apply, and the merge is the operator's own, not a force-merge. This is
# the operator's judgement, not a review. A red CI is refused.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); n=${2:?pull request number}; [[ $n =~ ^[0-9]+$ ]] || { say "waive.sh: N is a number"; exit 2; }
[ -f "$proj/.claude/wf.json" ] || { say "waive.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
app=$(jq -r .app "$proj/.claude/wf.json"); forge=$proj/.claude/hooks/forge; R=/repos/$app/pulls/$n
ci() { api operator GET "/repos/$app/commits/$1/status" | jq -r 'if (.statuses | length) == 0 then "none" else .state end'; }
pending() { api operator GET "$R/reviews" | jq -c '[.[] | select(.state == "REQUEST_REVIEW" and .user != null) | .user.login] | unique'; }
pr=$(api operator GET "$R") || exit 1
[ "$(jq -r .state <<<"$pr")" = open ] || { say "waive.sh: PR #$n is not open"; exit 1; }
case $(ci "$(jq -r .head.sha <<<"$pr")") in failure|error) say "waive.sh: CI of PR #$n is red: waiving the request does not make it mergeable"; exit 1;; esac

[ "$("$forge" dev pr-behind "$n")" = current ] || "$forge" dev update-branch "$n" >/dev/null   # before waiving: the new head may bring the request back
u=$(pending)
if [ "$u" = '[]' ]; then say "waive.sh: PR #$n has no pending review request"
else
  for _ in 1 2 3; do
    api operator DELETE "$R/requested_reviewers" "$(jq -nc --argjson u "$u" '{reviewers: $u}')" >/dev/null || exit 1
    sleep 2; u=$(pending); [ "$u" = '[]' ] && break
  done
  [ "$u" = '[]' ] || { say "waive.sh: the forge asks again for a review of PR #$n: $u"; exit 1; }
  api operator POST "/repos/$app/issues/$n/comments" '{"body":"Review request waived by the operator."}' >/dev/null || true
fi
t=$(jq -r '.head.ref | capture("^agent/t(?<n>[0-9]+)$").n // empty' <<<"$pr")   # the pipeline's review packet of that task is no longer needed
note=; [ -z "$t" ] || { rm -f "$STATE/hook/${app//\//_}-t$t.head" "$proj/.claude/wf/review/t$t.md"; note=$STATE/hook/note-${app//\//_}-t$t; }

s=$(ci "$(api operator GET "$R" | jq -r .head.sha)")
if [ "$s" = success ]; then   # CI is done, so no scheduled merge will fire: merge now
  for _ in 1 2 3 4 5 6 7 8; do
    code=$(api_raw operator POST "$R/merge" '{"Do":"squash","delete_branch_after_merge":true}')
    [ "$code" = 405 ] && grep -qi 'try again later' "$BODY" 2>/dev/null || break; sleep 2
  done
  [ "$code" = 200 ] || { say "waive.sh: merge of PR #$n answered $code: $(jq -r '.message // empty' "$BODY")"; exit 1; }
  [ -z "$note" ] || rm -f "$note"; say "review request of PR #$n waived, merged (CI success)"
else
  "$forge" dev automerge "$n" >/dev/null || { say "waive.sh: could not schedule the merge of PR #$n"; exit 1; }
  [ -z "$note" ] || echo "PR #$n: the review request was waived; CI is $s, the forge merges it when it is green" >"$note"
  say "review request of PR #$n waived; CI is $s, the forge merges it when it is green"
fi
