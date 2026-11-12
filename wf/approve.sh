#!/bin/bash
# approve.sh PROJECT_DIR N: the operator's own review of pull request N: an approval as `operator`. It answers the operator's review request
# (the task was marked review:operator), which is what the forge holds the merge for; the PR then merges by the normal rules once CI is
# green and any other requested review is in. Says what is still holding it.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); n=${2:?pull request number}; [[ $n =~ ^[0-9]+$ ]] || { say "approve.sh: N is a number"; exit 2; }
[ -f "$proj/.claude/wf.json" ] || { say "approve.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
app=$(jq -r .app "$proj/.claude/wf.json"); R=/repos/$app/pulls/$n
pr=$(api operator GET "$R") || exit 1
[ "$(jq -r .state <<<"$pr")" = open ] || { say "approve.sh: PR #$n is not open"; exit 1; }
api operator POST "$R/reviews" "$(jq -nc --arg c "$(jq -r .head.sha <<<"$pr")" '{event: "APPROVED", commit_id: $c, body: "Approved by the operator."}')" >/dev/null || exit 1
for _ in $(seq 10); do   # the forge merges within seconds when nothing else holds it
  [ "$(api operator GET "$R" | jq -r .merged)" = true ] && { say "PR #$n approved by the operator, merged"; exit 0; }; sleep 3
done
wait_for=$(api operator GET "$R/reviews" | jq -r '[.[] | select(.state == "REQUEST_REVIEW" and .user != null) | .user.login] | unique | join(", ")')
say "PR #$n approved by the operator, not merged yet: ${wait_for:+still waiting for the review of $wait_for}${wait_for:-CI is not green or the forge is still checking}"
