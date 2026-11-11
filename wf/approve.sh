#!/bin/bash
# approve.sh PROJECT_DIR N: the operator accepts pull request N of a project without a reviewer agent: an approval as `operator`, then,
# once CI is green, the operator's own merge (force: it overrides the pending review request of the risk class; CODEOWNERS and the
# protected files stay as they are). The pipeline's review stage is skipped, so this is the operator's judgement, not a review.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); n=${2:?pull request number}; [[ $n =~ ^[0-9]+$ ]] || { say "approve.sh: N is a number"; exit 2; }
[ -f "$proj/.claude/wf.json" ] || { say "approve.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
app=$(jq -r .app "$proj/.claude/wf.json")
pr=$(api operator GET "/repos/$app/pulls/$n") || exit 1
[ "$(jq -r .state <<<"$pr")" = open ] || { say "approve.sh: PR #$n is not open"; exit 1; }
sha=$(jq -r .head.sha <<<"$pr"); s=none
for _ in $(seq 60); do   # CI of this head, at most 5 minutes
  s=$(api operator GET "/repos/$app/commits/$sha/status" | jq -r 'if (.statuses | length) == 0 then "none" else .state end')
  case $s in success|failure|error) break;; esac; sleep 5
done
[ "$s" = success ] || { say "approve.sh: CI of PR #$n is $s: not approved"; exit 1; }
api operator POST "/repos/$app/pulls/$n/reviews" '{"event":"APPROVED","body":"Accepted by the operator without a review."}' >/dev/null || true
code=$(api_raw operator POST "/repos/$app/pulls/$n/merge" '{"Do":"squash","force_merge":true,"delete_branch_after_merge":true}')
[ "$code" = 200 ] || { say "approve.sh: merge of PR #$n answered $code: $(jq -r '.message // empty' "$BODY")"; exit 1; }
t=$(jq -r '.head.ref | capture("^agent/t(?<n>[0-9]+)$").n // empty' <<<"$pr")   # the pipeline's review packet of that task is no longer needed
[ -z "$t" ] || rm -f "$STATE/${app//\//_}-t$t.head" "$STATE/hook/${app//\//_}-t$t.head" "$proj/.claude/wf/review/t$t.md"
say "PR #$n approved by the operator and merged (CI success)"
