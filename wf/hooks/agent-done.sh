#!/bin/bash
# SubagentStop hook: Claude Code runs it on the host when a subagent finishes, and this is where the pipeline starts. The
# agent never calls the forge and holds no credential; its role is the agent_type that Claude Code reports.
#   developer  jailed make ci-fast -> push -> PR (first round) with the merge scheduled -> wait for CI. Whatever is wrong,
#              a red CI included, goes back to the developer as feedback (exit 2); after 3 rounds the hook gives up.
#   reviewer   posts REVIEW.md as approve or request-changes on the PR of its branch, bound to the head it read; an approval
#              first brings a PR that fell behind main up to date (a new head would dismiss the approval, so the order matters).
# The server merges after approval and green CI. The hook acts only inside <project>/.claude/worktrees/*.
set -uo pipefail
HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")"); FORGE=$HERE/../forge
in=$(cat); type=$(jq -r '.agent_type // ""' <<<"$in"); cwd=$(jq -r '.cwd // ""' <<<"$in")
tell() { jq -nc --arg m "$1" '{systemMessage: $m}'; exit 0; }   # to the operator; the agent may stop
case $type in developer|reviewer) ;; *) exit 0;; esac
top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || tell "pipeline not started: $cwd is not a git checkout"
case $top in */.claude/worktrees/*) ;; *) tell "pipeline not started: the $type did not work in a worktree ($top)";; esac
export FORGE_WORK=${top%%/.claude/worktrees/*}
cd "$top" || exit 0
strikes=$(git rev-parse --absolute-git-dir)/wf-strikes
strike() { # MESSAGE: back to the agent (it continues); the third time the hook gives up
  local n=$(( $(cat "$strikes" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$strikes"
  [ "$n" -lt 4 ] || tell "pipeline stopped after 3 rounds with the $type: $1"
  echo "$1" >&2; exit 2; }
done_() { rm -f "$strikes"; tell "$1"; }

developer() {
  local b n out pr s waited ups log
  b=$(git symbolic-ref --short HEAD 2>/dev/null) || tell "pipeline not started: detached HEAD"
  [ "$(git rev-list --count main..HEAD 2>/dev/null || echo 1)" != 0 ] || exit 0   # nothing committed, nothing to ship
  [[ $b =~ ^agent/t([0-9]+)$ ]] || strike "Commit on a branch named agent/t<N> for task N: git switch -c agent/t<N> keeps your commits. Then finish again."
  n=${BASH_REMATCH[1]}
  git diff --quiet HEAD -- || strike "Tracked files have uncommitted changes: commit them (stage by name), then finish again."
  out=$("$FORGE" dev sync 2>&1) || strike "$out"   # a branch cut from an older main would be blocked at the merge
  # hooks run outside the sandbox and make ci-fast runs code the agent wrote: jail it (read-only root, no network, no home)
  out=$("$HERE/jail.sh" "$top" make ci-fast 2>&1) || strike "make ci-fast is failing, fix it, commit and finish again:
$(tail -n 30 <<<"$out")"
  out=$("$FORGE" dev push --force-with-lease 2>&1) || strike "Push refused: $out"
  pr=$("$FORGE" dev pr-of) || strike "Cannot look up the PR."
  if [ -z "$pr" ]; then
    out=$("$FORGE" dev pr-open "$(git log -1 --format=%s)" "$n" 2>&1) || strike "PR not opened: $out"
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
      done_ "PR #$pr: CI green, merge scheduled (it waits for the review when the PR needs one)";;
    failure|error)
      log=$("$FORGE" dev ci-log "$pr" 2>&1 | tail -n 40)
      # a job that could not even fetch its actions is a network problem of the environment: tell the operator, do not send the agent after it
      grep -qiE 'could not resolve host|dns server refused|could not fetch remote' <<<"$log" && tell "PR #$pr: CI failed on the network (the runner could not fetch its actions), not on the code: re-run the CI"
      strike "CI is red on PR #$pr. Log:
$log
Fix it, commit and finish again.";;
    *) tell "PR #$pr: CI had not finished in time ($s)";;
  esac
}

reviewer() {
  local f=REVIEW.md br v sha pr out
  [ -f "$f" ] && [ ! -L "$f" ] || strike "Write REVIEW.md in your worktree: line 1 'branch: agent/t<N>', line 2 'verdict: approve' or 'verdict: request-changes', then your comments. Then finish again."
  br=$(sed -n '1s/^branch: *//p' "$f"); v=$(sed -n '2s/^verdict: *//p' "$f")
  [[ $br =~ ^agent/t[0-9]+$ && ( $v == approve || $v == request-changes ) ]] || strike "REVIEW.md must start with 'branch: agent/t<N>' and 'verdict: approve' or 'verdict: request-changes'."
  sha=$(git rev-parse "refs/heads/$br" 2>/dev/null) || strike "There is no branch $br in this repository."
  pr=$("$FORGE" review pr-of "$br") && [ -n "$pr" ] || strike "$br has no open PR yet."
  if [ "$v" = approve ]; then
    head=$("$FORGE" review pr-show "$pr" | sed -n '1s/.* head=\([0-9a-f]*\)$/\1/p')
    [ "$head" = "$sha" ] || strike "PR #$pr is not open at $sha (head is ${head:-unknown}): read the current branch and review again."
    out=$("$FORGE" dev update-branch "$pr" 2>&1) || strike "$out"
    if [ "$out" = updated ]; then   # main moved while the PR waited: the new head carries the approval, the merge is scheduled again
      sha=$("$FORGE" review pr-show "$pr" | sed -n '1s/.* head=\([0-9a-f]*\)$/\1/p')
      "$FORGE" dev automerge "$pr" >/dev/null 2>&1
    fi
  fi
  out=$("$FORGE" review "$v" "$pr" "$sha" "$f" 2>&1) || strike "Review not posted: $out"
  [ "$v" != approve ] || "$FORGE" dev merge-now "$pr" >/dev/null 2>&1 || "$FORGE" dev automerge "$pr" >/dev/null 2>&1   # merge now if CI is done, else keep the schedule
  done_ "PR #$pr: $out"
}

"$type"
