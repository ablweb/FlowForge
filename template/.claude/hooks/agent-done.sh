#!/bin/bash
# SubagentStop hook: Claude Code runs it on the host when a subagent finishes, and this is where the pipeline starts. Agents
# have file tools only (no shell, no git, no credential): everything git and forge happens here. The role is the agent_type
# Claude Code reports, the task number N comes from the operator's prompt ("Task #N"), the agent's answer from its last message.
#   developer  commits the worktree's changes on agent/t<N> -> rebase onto the forge's main -> the jailed quick check (ci.fast of
#              .claude/wf.json, e.g. make ci-fast) -> push ->
#              PR (first round) with the merge scheduled -> wait for CI. Whatever is wrong, a red CI included, goes back to the
#              developer as feedback (exit 2); after 5 rounds the hook gives up. A PR left waiting for its review gets a review
#              packet: .claude/wf/review/t<N>.md, the forge's diff and the worktree that holds the branch.
#   reviewer   posts the verdict of its last message on the PR of task N, bound to the head of the packet; an approval first
#              brings a PR that fell behind main up to date (a new head would dismiss the approval, so the order matters).
# The server merges after approval and green CI. The hook's own state (strikes, packet heads) is in the per-user state folder
# (lib.sh), outside the project and out of the agents' reach.
set -uo pipefail
HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")"); FORGE=$HERE/forge
. "$HERE/lib.sh"; ST=$STATE/hook; MAX=5
in=$(cat); field() { jq -r --arg k "$1" '.[$k] // ""' <<<"$in"; }
type=$(field agent_type); cwd=$(field cwd); id=$(field agent_id); tr=$(field agent_transcript_path); last=$(field last_assistant_message)
tell() { jq -nc --arg m "$1" '{systemMessage: $m}'; exit 0; }   # to the operator; the agent may stop
case $type in developer|reviewer) ;; *) exit 0;; esac
[[ $id =~ ^[A-Za-z0-9_-]+$ ]] || tell "pipeline not started: Claude Code gave no agent_id"
n=$(jq -rs 'map(select(.type == "user"))[0].message.content | if type == "string" then . else ([.[]? | select(.type == "text") | .text] | join(" ")) end' "$tr" 2>/dev/null |
  grep -oiEm1 'task #[0-9]+' | tr -dc 0-9)
[ -n "$n" ] || tell "pipeline not started: the $type's prompt names no task ('Task #N')"
top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || tell "pipeline not started: $cwd is not a git checkout"
export FORGE_WORK=${top%%/.claude/worktrees/*}
mkdir -p "$ST"
key=${FORGE_APP:-$(wfcfg .app)}; key=${key//\//_}-t$n; strikes=$ST/strikes-$id; packet=$FORGE_WORK/.claude/wf/review/t$n.md
strike() { # MESSAGE: back to the agent (it continues); after MAX rounds the hook gives up
  local k=$(( $(cat "$strikes" 2>/dev/null || echo 0) + 1 )); echo "$k" >"$strikes"
  [ "$k" -le "$MAX" ] || { rm -f "$strikes"; tell "pipeline stopped after $MAX rounds with the $type of task $n: $1"; }
  echo "$1" >&2; exit 2; }
done_() { rm -f "$strikes"; tell "$1"; }
head_of() { "$FORGE" review pr-show "$1" | sed -n '1s/.* head=\([0-9a-f]*\)$/\1/p'; }
changed() { git status --porcelain -z --untracked-files=all --no-renames | while IFS= read -r -d '' e; do printf '%s\n' "${e:3}"; done; }

reapply() { # main moved and the branch conflicts with it: put the change on main's files, conflict markers included, for the developer
  local base; base=$(git merge-base HEAD refs/wf/main) && git diff --binary "$base" HEAD >"$ST/$key.patch" || tell "pipeline stopped: cannot rebase agent/t$n"
  git reset -q --hard refs/wf/main && { git apply --3way "$ST/$key.patch" >/dev/null 2>&1; git reset -q; }
  strike "main moved and your change conflicts with it. Your files now hold main's version with your change applied, and conflict markers (<<<<<<< ======= >>>>>>>) where both changed: $(git diff --name-only | tr '\n' ' ')
Resolve the markers, keeping both intents, and finish again."
}

pack() { # PR: the review packet the reviewer reads; the head its verdict binds to stays in the state folder
  local head d; head=$(head_of "$1"); d=$("$FORGE" review pr-diff "$1") || return 1
  mkdir -p "${packet%/*}" && echo "$head" >"$ST/$key.head"
  printf '# Review of task #%s\n\nPR #%s at %s, branch agent/t%s. The branch files are in %s/\n\n~~~~~diff\n%s\n~~~~~\n' \
    "$n" "$1" "$head" "$n" "${top#"$FORGE_WORK"/}" "$d" >"$packet"
}

developer() {
  local b=agent/t$n cur out rc pr s waited ups log bad subj fast
  case $top in */.claude/worktrees/*) ;; *) tell "pipeline not started: the developer did not work in a worktree ($top)";; esac
  cd "$top" || exit 0
  cur=$(git symbolic-ref --short HEAD 2>/dev/null) || tell "pipeline not started: detached HEAD in $top"
  if [ -n "$(changed)" ]; then
    bad=$(changed | python3 "$HERE/paths.py" outside | tr '\n' ' ')
    [ -z "$bad" ] || tell "pipeline not started: the developer of task $n changed files outside its zone: $bad"
    bad=$(changed | while IFS= read -r f; do [ -f "$f" ] && grep -qE '^(<<<<<<<|>>>>>>>)( |$)' "$f" && printf '%s ' "$f"; done)
    [ -z "$bad" ] || strike "Conflict markers are left in: $bad. Resolve them and finish again."
    if [ "$cur" != "$b" ]; then
      git show-ref -q --verify "refs/heads/$b" && tell "pipeline not started: branch $b already exists (is another developer on task $n?)"
      git switch -q -c "$b" || tell "pipeline not started: cannot create $b in $top"
    fi
    subj=$(printf '%s\n' "$last" | sed -e 's/^[[:space:]>*#`-]*//' -e 's/[[:space:]`*]*$//' | grep -m1 . | cut -c1-72)
    git add -A && git -c core.hooksPath=/dev/null -c commit.gpgsign=false -c user.name=bot-dev \
      -c "user.email=bot-dev@$EMAIL_DOMAIN" commit -q -m "${subj:-task $n}" ||
      tell "pipeline stopped: commit failed in $top"
  elif [ "$cur" != "$b" ]; then exit 0   # nothing changed, nothing to ship
  fi
  out=$("$FORGE" dev sync 2>&1); rc=$?   # a branch cut from an older main would be blocked at the merge
  [ $rc = 3 ] && reapply; [ $rc = 0 ] || tell "pipeline stopped (task $n): $out"
  # hooks run outside any sandbox and the quick check runs code the agent wrote: jail it (read-only root, no network, no home)
  fast=$(wfcfg .ci.fast); fast=${fast:-make ci-fast}
  out=$("$HERE/jail.sh" "$top" sh -c "$fast" 2>&1) || strike "$fast is failing, fix the files and finish again:
$(tail -n 30 <<<"$out")"
  out=$("$FORGE" dev push --force-with-lease 2>&1) || tell "pipeline stopped (task $n): push refused: $out"
  pr=$("$FORGE" dev pr-of) || tell "pipeline stopped (task $n): cannot look up the PR"
  if [ -z "$pr" ]; then
    out=$("$FORGE" dev pr-open "$(git log -1 --format=%s)" "$n" 2>&1) || tell "pipeline stopped (task $n): PR not opened: $out"
    pr=$(sed -n 's/^PR #\([0-9]*\) .*/\1/p' <<<"$out")
    "$FORGE" dev task-status "$n" in-review >/dev/null 2>&1
  fi
  "$FORGE" dev automerge "$pr" >/dev/null 2>&1   # right after the push, while CI is still pending; an existing schedule is fine
  # wait for CI; a PR that has no approval yet and falls behind main (another PR merged) is brought up to date, up to 3 times
  waited=0; ups=0
  while :; do
    s=$("$FORGE" dev ci-wait "$pr" 20 | sed -n 's/^ci: \([a-z]*\) .*/\1/p')
    if [ "$("$FORGE" dev pr-behind "$pr")" = behind ] && [ "$ups" -lt 3 ]; then
      "$FORGE" dev update-branch "$pr" >/dev/null 2>&1 && "$FORGE" dev automerge "$pr" >/dev/null 2>&1; ups=$((ups + 1)); continue
    fi
    case $s in
      success)   # merge now; if the forge refuses because main moved in the meantime, update the PR and wait for the new run
        "$FORGE" dev merge-now "$pr" >/dev/null 2>&1 && break
        if [ "$("$FORGE" dev pr-behind "$pr")" = behind ] && [ "$ups" -lt 3 ]; then
          "$FORGE" dev update-branch "$pr" >/dev/null 2>&1 && "$FORGE" dev automerge "$pr" >/dev/null 2>&1; ups=$((ups + 1)); continue
        fi
        break;;
      failure|error)   # a run cancelled by a newer one (an update of the PR) reports failure for a moment: believe it only if it stays
        sleep 15; s=$("$FORGE" dev ci-wait "$pr" 1 | sed -n 's/^ci: \([a-z]*\) .*/\1/p'); case $s in failure|error) break;; esac;;
    esac
    waited=$((waited + 20)); [ "$waited" -lt 600 ] || break
  done
  case $s in
    success) "$FORGE" dev merge-now "$pr" >/dev/null 2>&1   # a class A PR merges now; one that needs a review answers 405 and waits
      "$FORGE" dev pr-show "$pr" | head -1 | grep -q 'merged=true' && done_ "PR #$pr (task $n): CI green, merged"
      pack "$pr" || tell "PR #$pr (task $n): CI green, but the review packet could not be written"
      done_ "PR #$pr (task $n): CI green, waiting for its review: start the reviewer with 'Review task #$n.'";;
    failure|error)
      log=$("$FORGE" dev ci-log "$pr" 2>&1 | tail -n 40)
      # a job that could not even fetch its actions is a network problem of the environment: tell the operator, do not send the agent after it
      grep -qiE 'could not resolve host|dns server refused|could not fetch remote' <<<"$log" && tell "PR #$pr: CI failed on the network (the runner could not fetch its actions), not on the code: re-run the CI"
      strike "CI is red on PR #$pr. Log:
$log
Fix the files and finish again.";;
    *) tell "PR #$pr: CI had not finished in time ($s)";;
  esac
}

reviewer() {
  local v body sha pr head out
  [ -n "$last" ] || last=$(jq -rs '[.[] | select(.type == "assistant") | .message.content[]? | select(.type == "text") | .text] | last // ""' "$tr" 2>/dev/null)
  v=$(printf '%s\n' "$last" | grep -m1 . | sed -n 's/^[[:space:]*`]*verdict:[[:space:]]*\([a-z-]*\).*/\1/p')
  body=$(printf '%s\n' "$last" | awk 'f; NF && !f {f = 1}')   # everything after the verdict line
  [[ $v == approve || $v == request-changes ]] || strike "Your final message must start with 'verdict: approve' or 'verdict: request-changes', then your comments."
  [ "$v" = approve ] || [ -n "${body//[[:space:]]/}" ] || strike "request-changes needs your comments after the verdict line."
  [ -f "$ST/$key.head" ] || tell "review of task $n not posted: there is no review packet (the developer's pipeline has not finished)"
  sha=$(cat "$ST/$key.head")
  pr=$("$FORGE" review pr-of "agent/t$n") && [ -n "$pr" ] || tell "review of task $n not posted: agent/t$n has no open PR"
  head=$(head_of "$pr")
  [ "$head" = "$sha" ] || strike "PR #$pr moved on since your packet (head ${head:0:7}, you read ${sha:0:7}): read .claude/wf/review/t$n.md again and give your verdict again."
  if [ "$v" = approve ]; then
    out=$("$FORGE" dev update-branch "$pr" 2>&1) || tell "review of task $n not posted: $out"
    if [ "$out" = updated ]; then   # main moved while the PR waited: the new head carries the approval, the merge is scheduled again
      sha=$(head_of "$pr"); "$FORGE" dev automerge "$pr" >/dev/null 2>&1
    fi
  fi
  out=$("$FORGE" review "$v" "$pr" "$sha" - <<<"$body" 2>&1) || tell "review of task $n not posted: $out"
  if [ "$v" = approve ]; then
    rm -f "$ST/$key.head" "$packet"
    "$FORGE" dev merge-now "$pr" >/dev/null 2>&1 || "$FORGE" dev automerge "$pr" >/dev/null 2>&1   # merge now if CI is done, else keep the schedule
  fi
  done_ "PR #$pr (task $n): $out"
}

"$type"
