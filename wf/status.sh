#!/bin/bash
# status.sh [PROJECT_DIR]: what is going on, in one screen: the stack, then (PROJECT_DIR, default the current folder when it is a mounted
# project) its tasks by status, its open pull requests with CI and review state, the agents' worktrees and the pipeline's pending
# state. Read-only; the operator's token is used and never printed.
set -uo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:-.}" && pwd)
echo "== stack"
v=$(curl -fsS -m 3 "$BASE/api/v1/version" 2>/dev/null | jq -r .version) || v=
[ -n "$v" ] && echo "forge $BASE  $v" || { echo "forge $BASE  NOT REACHABLE (wf/forgejo.sh up)"; exit 1; }
podman ps --format '{{.Names}} {{.Status}}' 2>/dev/null | grep '^forge-wf-' | sed 's/^/  /'
[ -f "$proj/.claude/wf.json" ] || { echo "(no project: $proj is not mounted)"; exit 0; }
app=$(jq -r .app "$proj/.claude/wf.json"); tasks=$(jq -r .tasks "$proj/.claude/wf.json")
echo; echo "== project $app   roles: $(jq -r '.agents.roles // {developer: "implement", reviewer: "review"} | to_entries | map(.key + "=" + (.value | if type == "object" then .stage else . end)) | join(" ")' "$proj/.claude/wf.json")"
echo "   policy: follow=$(jq -r '.policy.follow // "always"' "$proj/.claude/wf.json") review=$(jq -r '.policy.review // "exception"' "$proj/.claude/wf.json")"
echo "-- tasks of $tasks (open)"
api operator GET "/repos/$tasks/issues?state=open&type=issues&limit=50" 2>/dev/null |
  jq -r '.[] | "  #\(.number) [\([.labels[].name] | join(", "))] \(.title)"' | sort -V
echo "-- pull requests (open)"
prs=$(api operator GET "/repos/$app/pulls?state=open&limit=50" 2>/dev/null)
if [ "$(jq length <<<"$prs")" = 0 ]; then echo "  none"; else
  for n in $(jq -r '.[].number' <<<"$prs"); do
    p=$(jq -c --argjson n "$n" '.[] | select(.number == $n)' <<<"$prs"); sha=$(jq -r .head.sha <<<"$p")
    ci=$(api operator GET "/repos/$app/commits/$sha/status" 2>/dev/null | jq -r 'if (.statuses | length) == 0 then "no CI yet" else .state end')
    rv=$(api operator GET "/repos/$app/pulls/$n/reviews" 2>/dev/null | jq -r '[.[] | .user.login + ":" + .state] | join(" ")')
    printf '  #%s %s  [%s]  CI %s  reviews: %s\n' "$n" "$(jq -r .title <<<"$p")" "$(jq -r .head.ref <<<"$p")" "$ci" "${rv:--}"
  done
fi
echo "-- last merged"
for n in $(api operator GET "/repos/$app/pulls?state=closed&limit=10" 2>/dev/null | jq -r '[.[] | select(.merged) | .number] | .[0:3][]'); do
  api operator GET "/repos/$app/pulls/$n" 2>/dev/null | jq -r '"  #\(.number) \(.title | .[0:60])  (merged by \(.merged_by.login // "?"), \(.merged_at[0:16]))"'
done
echo "-- agents' worktrees ($proj/.claude/worktrees)"
if ls "$proj"/.claude/worktrees/*/ >/dev/null 2>&1; then
  for w in "$proj"/.claude/worktrees/*/; do
    w=${w%/}; dirty=$(git -C "$w" status --porcelain 2>/dev/null | wc -l)
    printf '  %s  %s  "%s"  %s uncommitted\n' "$(basename "$w")" "$(git -C "$w" symbolic-ref --short HEAD 2>/dev/null || echo detached)" "$(git -C "$w" log -1 --format=%s 2>/dev/null | cut -c1-50)" "$dirty"
  done
else echo "  none"; fi
echo "-- pipeline state ($STATE/hook)"
key=${app//\//_}; found=0
heads=$(jq -r '.[].head.sha' <<<"$prs")
for f in "$STATE"/hook/"$key"-t*.head; do   # a packet counts only while its PR is open at that head
  [ -e "$f" ] && grep -qx "$(cat "$f")" <<<"$heads" && { found=1; echo "  review packet of task $(basename "${f%.head}" | sed 's/.*-t//'): PR head $(cut -c1-7 "$f"), waiting for its verdict"; }
done
for f in $(find "$STATE/hook" -maxdepth 1 \( -name 'strikes-*' -o -name 'nudge-*' \) -mmin -60 2>/dev/null); do found=1; echo "  recent: $(basename "$f")"; done
[ $found = 1 ] || echo "  nothing pending"
