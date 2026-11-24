#!/bin/bash
# status.sh PROJECT_DIR --wait N: waits until the pipeline hook has ended on task N (it runs for up to 4 minutes after an agent hands back) and prints its word
# (the note of the task in the state folder); exit 3 when there is none or it is still running. Without --wait:
# status.sh [PROJECT_DIR]: what is going on, in one screen: the stack, then (PROJECT_DIR, default the current folder when it is a mounted
# project) its tasks by status, its open pull requests with CI and review state, the agents' worktrees and the pipeline's pending
# state. Read-only; the operator's token is used and never printed.
set -uo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:-.}" && pwd)
note_of() { echo "$STATE/hook/note-$(jq -r .app "$proj/.claude/wf.json" | tr / _)-t$1"; }   # TASK: the hook's last word on it
if [ "${2:-}" = --wait ]; then
  [ -f "$proj/.claude/wf.json" ] && [[ ${3:-} =~ ^[0-9]+$ ]] || { echo "usage: status.sh PROJECT_DIR --wait TASK_NUMBER (a mounted project)"; exit 2; }
  f=$(note_of "$3"); start=$SECONDS; seen=
  while [ $((SECONDS - start)) -lt 270 ]; do
    if [ -e "$f" ]; then
      age=$(( $(date +%s) - $(stat -c %Y "$f") ))
      if [ "$(cut -c1-7 "$f")" = running ]; then seen=1
      elif [ -n "$seen" ] || [ "$age" -lt 30 ]; then cat "$f"; exit 0   # a word written while we waited, or just now
      elif [ $((SECONDS - start)) -ge 30 ]; then echo "(no new pipeline run since this word, $age s ago) $(cat "$f")"; exit 3; fi
    elif [ $((SECONDS - start)) -ge 30 ]; then echo "no pipeline note for task $3: the hook did not run"; exit 3; fi
    sleep 3
  done
  echo "the hook is still running after 4 minutes: $(cat "$f")"; exit 3
fi
echo "== stack"
if [ "$(jq -r '.forge.host // "forgejo"' "$proj/.claude/wf.json" 2>/dev/null)" = github ]; then echo "forge github.com (the stack of this machine is not used)"
else   # the local Forgejo stack
  v=$(curl -fsS -m 3 "$BASE/api/v1/version" 2>/dev/null | jq -r .version) || v=
  [ -n "$v" ] && echo "forge $BASE  $v" || { echo "forge $BASE  NOT REACHABLE (wf/forgejo.sh up)"; exit 1; }
  podman ps --format '{{.Names}} {{.Status}}' 2>/dev/null | grep '^forge-wf-' | sed 's/^/  /'
fi
[ -f "$proj/.claude/wf.json" ] || { echo "(no project: $proj is not mounted)"; exit 0; }
app=$(jq -r .app "$proj/.claude/wf.json"); tasks=$(jq -r '.tasks // empty' "$proj/.claude/wf.json"); forge=$proj/.claude/hooks/forge; ciprofile=; [ "$(jq -r '.profile // "agents"' "$proj/.claude/wf.json")" = ci ] && ciprofile=1
if [ -n "$ciprofile" ]; then echo; echo "== project $app   profile: ci (the CI and the risk classes; no agents, no tasks)"; else
echo; echo "== project $app   roles: $(jq -r '.agents.roles // {} | to_entries | map(.key + "=" + (.value | if type == "object" then .stage else . end)) | join(" ")' "$proj/.claude/wf.json")"
echo "   policy: follow=$(jq -r '.policy.follow // "always"' "$proj/.claude/wf.json") review=$(jq -r '.policy.review // "exception"' "$proj/.claude/wf.json")"
"$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/notify.sh" show | sed 's/^/   notify  /'
echo "-- tasks of $tasks (open)"
"$forge" operator task-list 2>/dev/null |
  jq -r '.[] | "  #\(.number) [\(.labels | join(", "))] \(.title)"' | sort -V
echo "-- the pipeline's last word per open task (wf/status.sh PROJECT_DIR --wait N waits for it)"
opens=" $("$forge" operator task-list 2>/dev/null | jq -r '.[].number' | tr '\n' ' ') "
nf=0; for f in $(find "$STATE/hook" -maxdepth 1 -name "note-${app//\//_}-t*" -mmin -1440 2>/dev/null | sort -V); do
  [[ $opens == *" ${f##*-t} "* ]] || continue   # a closed task has nothing left to say
  nf=1; printf '  task %s (%s s ago): %s\n' "${f##*-t}" "$(( $(date +%s) - $(stat -c %Y "$f") ))" "$(head -c 700 "$f" | tr '\n' ' ')"
done; [ $nf = 1 ] || echo "  none"
fi
echo "-- pull requests (open)"
prs=$("$forge" operator pr-list open 2>/dev/null)
if [ "$(jq length <<<"$prs")" = 0 ]; then echo "  none"; else
  for n in $(jq -r '.[].number' <<<"$prs"); do
    p=$(jq -c --argjson n "$n" '.[] | select(.number == $n)' <<<"$prs"); sha=$(jq -r .head_sha <<<"$p")
    ci=$("$forge" operator ci-state "$sha" 2>/dev/null); [ "$ci" != none ] || ci="no CI yet"
    rv=$("$forge" operator reviews "$n" 2>/dev/null | jq -r '[.[] | .user + ":" + .state] | join(" ")')
    printf '  #%s %s  [%s]  CI %s  reviews: %s\n' "$n" "$(jq -r .title <<<"$p")" "$(jq -r .head_ref <<<"$p")" "$ci" "${rv:--}"
  done
fi
echo "-- last merged"
"$forge" operator pr-list merged 2>/dev/null | jq -r '.[] | "  #\(.number) \(.title | .[0:60])  (merged by \(.merged_by // "?"), \(.merged_at[0:16]))"'
if [ -z "$ciprofile" ]; then
echo "-- agents' worktrees ($proj/.claude/worktrees)"
if ls "$proj"/.claude/worktrees/*/ >/dev/null 2>&1; then
  for w in "$proj"/.claude/worktrees/*/; do
    w=${w%/}; dirty=$(git -C "$w" status --porcelain 2>/dev/null | wc -l)
    printf '  %s  %s  "%s"  %s uncommitted\n' "$(basename "$w")" "$(git -C "$w" symbolic-ref --short HEAD 2>/dev/null || echo detached)" "$(git -C "$w" log -1 --format=%s 2>/dev/null | cut -c1-50)" "$dirty"
  done
else echo "  none"; fi
echo "-- pipeline state ($STATE/hook)"
key=${app//\//_}; found=0
heads=$(jq -r '.[].head_sha' <<<"$prs")
for f in "$STATE"/hook/"$key"-t*.head; do   # a packet counts only while its PR is open at that head
  [ -e "$f" ] && grep -qx "$(cat "$f")" <<<"$heads" && { found=1; echo "  review packet of task $(basename "${f%.head}" | sed 's/.*-t//'): PR head $(cut -c1-7 "$f"), waiting for its verdict"; }
done
for f in $(find "$STATE/hook" -maxdepth 1 -name 'strikes-*' -mmin -60 2>/dev/null); do found=1; echo "  recent: $(basename "$f")"; done
[ $found = 1 ] || echo "  nothing pending"
fi
