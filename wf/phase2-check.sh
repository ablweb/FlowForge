#!/bin/bash
# Phase 2 checks without a model (dev/phase2.md). usage: phase2-check.sh hook | autoreview | model | components | hookpar | jail | mount | project | github | all
#   hook     the project's .claude/hooks/agent-done.sh on a scratch repo, driven with synthetic SubagentStop input; CI runs for real
#   components  a project with two CI components on the forge: the hook per component, one CI job each, the job ci
#   hookpar  two developer hooks at the same time on one repository
#   jail     the bubblewrap jail around the quick check
#   mount    mount.sh and apply.sh on local projects (no forge)
#   project  a non-sample project mounted, put on the forge (setup.sh) and its rules changed (apply.sh)
#   package  the three packages built from wf/layers.json and installed on projects (offline)
#   github   the GitHub host on a throwaway repository, live (network, credentials, CI minutes); not part of all
# Rows use the helpers of env-check.sh. Agents are checked through the app: wf/zone-probe.sh (restrictions), wf/bench.sh (benchmark).
GROUP=${1:-all}
set -uo pipefail
ENVCHECK_LIB=1 . "$(dirname "${BASH_SOURCE[0]}")/env-check.sh"
set +e

HOOK= JAIL=   # the scripts of the project under test (its .claude/hooks), set once it is checked out

hookin() { # TYPE CWD TASK LAST [ID]: the SubagentStop input Claude Code sends; the prompt goes into a transcript file
  local id=${5:-$(basename "$2")-$1} p
  if [ -z "$3" ]; then p="Do the thing."; elif [ "$1" = reviewer ]; then p="Review task #$3."; else p="Task #$3: probe."; fi
  jq -nc --arg p "$p" '{type: "user", isSidechain: true, message: {role: "user", content: $p}}' >"$W/tr-$id.jsonl"
  [ -z "${TRMODEL:-}" ] || jq -nc --arg m "$TRMODEL" '{type: "assistant", message: {role: "assistant", model: $m, content: [{type: "text", text: "done"}]}}' >>"$W/tr-$id.jsonl"   # TRMODEL: the model the agent ran on
  [ -z "${CALL:-}" ] || jq -nc --arg n "${CALL%%|*}" --argjson i "${CALL#*|}" '{type: "assistant", message: {role: "assistant", content: [{type: "tool_use", id: "t1", name: $n, input: $i}]}}' >>"$W/tr-$id.jsonl"   # CALL='tool|{input}': the hand-in call in the transcript
  jq -nc --arg t "$1" --arg c "$2" --arg i "$id" --arg tr "$W/tr-$id.jsonl" --arg l "$4" \
    '{hook_event_name: "SubagentStop", agent_type: $t, cwd: $c, agent_id: $i, agent_transcript_path: $tr, last_assistant_message: $l, stop_hook_active: false}'
}
hook() { # TYPE CWD TASK LAST [ID]: run the hook as Claude Code does; stdout in $W/hout, stderr in $W/herr, returns its exit code
  hookin "$@" | timeout 700 "$HOOK" >"${HOUT:-$W/hout}" 2>"${HERR:-$W/herr}"
}
hout() { cat "${HOUT:-$W/hout}" "${HERR:-$W/herr}" | oneline; }
hook_run() { # OUT TYPE CWD TASK LAST: like hook(), for runs in parallel (OUT.o, OUT.e, OUT.rc)
  local o=$1; shift; hookin "$@" | timeout 700 "$HOOK" >"$o.o" 2>"$o.e"; echo $? >"$o.rc"
}
edit() { # KIND TAG DIR
  case $1 in
    A) printf '\nprobe %s\n' "$2" >>"$3/docs/usage.md" ;;
    B) printf '\n\ndef probe_%s():\n    return "%s"\n' "$2" "$2" >>"$3/src/wordtools/text.py"
       printf '\n\nclass Probe%sTest(unittest.TestCase):\n    def test_probe(self):\n        from wordtools.text import probe_%s\n        self.assertEqual(probe_%s(), "%s")\n' "$2" "$2" "$2" "$2" >>"$3/tests/test_text.py" ;;
    C) printf '# probe %s\n' "$2" >>"$3/.forgejo/workflows/ci.yml" ;;
    LINT) printf '\n\ndef probe_%s():   \n    return "%s"   \n\nimport json\n' "$2" "$2" >>"$3/src/wordtools/text.py"   # trailing whitespace, an unused import
       printf '\n\nclass Probe%sTest(unittest.TestCase):\n    def test_probe(self):\n        from wordtools.text import probe_%s\n        self.assertEqual(probe_%s(), "%s")\n' "$2" "$2" "$2" "$2" >>"$3/tests/test_text.py" ;;
    RED) printf '\n\nclass Red%sTest(unittest.TestCase):\n    def test_red(self):\n        self.assertTrue(False)\n' "$2" >>"$3/tests/test_text.py" ;;
    README) printf '\nreadme %s\n' "$2" >>"$3/README.md" ;;
    SLOW) printf '\n\nclass Slow%sTest(unittest.TestCase):\n    def test_slow(self):\n        self.assertTrue(False)\n' "$2" >>"$3/tests/slow/test_cli_golden.py" ;;
  esac
}
checkout_of() { # REPO DIR: bot-dev's checkout of operator/REPO
  git_as bot-dev clone -q "$BASE/$OWNER/$1.git" "$2" && git -C "$2" config user.name bot-dev && git -C "$2" config user.email "bot-dev@$EMAIL_DOMAIN"
}
mkwt() { # NAME: a worktree under <project>/.claude/worktrees, as isolation: worktree makes it, from the latest main
  git_as bot-dev -C "$P" pull -q --ff-only origin main 2>/dev/null
  git -C "$P" worktree add -q "$P/.claude/worktrees/$1" -b "worktree-$1" && echo "$P/.claude/worktrees/$1"
}
fresh() { rm -f "$STATE/hook/strikes-$1"; }   # ID
keyfile() { echo "$STATE/hook/${OWNER}_${APP}-t$1.head"; }   # TASK: where the hook keeps the head a packet was written for
# PRs are found by title (the commit subject): a merged PR whose branch is deleted no longer reports its head branch
prn() { api wf-admin GET "$(R $APP)/pulls?state=all&limit=50" | jq -r --arg b "$1" '[.[] | select(.title == $b)] | first | .number // empty'; }
nprs() { api wf-admin GET "$(R $APP)/pulls?state=all&limit=50" | jq --arg b "$1" '[.[] | select(.title == $b)] | length'; }
posted() { api wf-admin GET "$(R $APP)/pulls/$1/reviews" | jq '[.[] | select(.state != "REQUEST_REVIEW")] | length'; }
wait_merged() { local t=${2:-120}; while [ "$t" -gt 0 ]; do [ "$(pr_field "$1" .merged)" = true ] && return 0; sleep 3; t=$((t - 3)); done; return 1; }

# ---------------------------------------------------------------- hook
mkrepo() { [ "$(api_raw wf-admin GET "/repos/$OWNER/$1")" = 200 ] || api wf-admin POST "/admin/users/$OWNER/repos" "$(jq -n --arg n "$1" --argjson p "${2:-false}" '{name: $n, private: $p, default_branch: "main", auto_init: false}')" >/dev/null; }   # NAME [PRIVATE]: an empty repository, as the user creates it on the forge
setup_pushed() { # PROJECT APP: the forge side as a user does it: the empty repository, the push of main (the user's), setup.sh for the rules
  mkrepo "$2" && mkrepo "$2-tasks" true && git_as wf-admin -C "$1" push -q "$BASE/$OWNER/$2.git" HEAD:refs/heads/main && "$WF_ROOT/wf/setup.sh" "$1" 2>&1
}

scenario_hook() {
  local P=$W/proj a b c d e f g s1 s2 rw n rc got sha
  export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS
  checkout_of "$APP" "$P" || { fail H00 "project checkout of the scratch repo" "clone failed"; return; }
  HOOK=$P/.claude/hooks/agent-done.sh

  a=$(mkwt g1)
  s1=$(mkwt st1); s2=$(mkwt st2)   # cut from this main; it moves before they ship
  edit A h22 "$s1"; edit README stale "$s2"
  hook Explore "$a" 1 ""; rc=$?
  [ $rc = 0 ] && [ ! -s "$W/hout" ] && [ ! -s "$W/herr" ] && pass H01 "other agent types are ignored" || fail H01 "other agent types are ignored" "rc=$rc $(hout)"
  edit A h2 "$P"; hook developer "$P" 1 "docs: h2"; rc=$?; git -C "$P" checkout -q -- .
  [ $rc = 0 ] && grep -q 'pipeline not started' "$W/hout" && pass H02 "developer outside a worktree (the operator's own checkout): nothing is shipped" "$(hout | cut -c1-70)" || fail H02 "developer outside a worktree" "rc=$rc $(hout)"
  hook developer "$a" 1 "nothing"; rc=$?
  [ $rc = 0 ] && [ ! -s "$W/hout" ] && [ ! -s "$W/herr" ] && pass H03 "developer that changed nothing: silent exit" || fail H03 "developer that changed nothing" "rc=$rc $(hout)"

  b=$(mkwt g2); edit A h4 "$b"
  hook developer "$b" "" "docs: h4"; rc=$?
  [ $rc = 0 ] && grep -q "names no task" "$W/hout" && [ "$(git -C "$b" symbolic-ref --short HEAD)" = worktree-g2 ] \
    && pass H04 "a prompt without 'Task #N': the operator is told, nothing committed" || fail H04 "prompt without a task number" "rc=$rc $(hout)"
  d=$(mkwt g4); edit C h7 "$d"
  hook developer "$d" 7 "ci: h7"; rc=$?
  [ $rc = 0 ] && grep -q 'outside its zone: .forgejo/workflows/ci.yml' "$W/hout" && ! branch_exists agent/t7 \
    && pass H05 "a change outside the agent zone (class C): the operator is told, file named, nothing committed or pushed" || fail H05 "change outside the zone" "rc=$rc $(hout)"

  c=$(mkwt g3); edit RED h6 "$c"
  hook developer "$c" 6 "test: red"; rc=$?
  [ $rc = 2 ] && grep -q 'ci-fast is failing' "$W/herr" && grep -q 'FAIL' "$W/herr" && ! branch_exists agent/t6 \
    && pass H06 "red make ci-fast: failing test comes back, nothing pushed" "$(grep -m1 'FAIL' "$W/herr" | oneline)" || fail H06 "red make ci-fast" "rc=$rc $(hout)"
  got=""; for _ in 2 3 4 5 6; do hook developer "$c" 6 "test: red"; got+="$? "; done
  [ "$got" = "2 2 2 2 0 " ] && grep -q 'after 5 rounds' "$W/hout" && pass H08 "five rounds of feedback, then the hook gives up and tells the operator" "$got" || fail H08 "strike limit" "$got $(hout)"

  e=$(mkwt a1); edit A h9 "$e"
  hook developer "$e" 1 "docs: probe h9
More words the agent wrote."; rc=$?; n=$(prn "docs: probe h9")
  [ $rc = 0 ] && grep -q 'CI green' "$W/hout" && [ -n "$n" ] && [ "$(pr_field "$n" .user.login)" = bot-dev ] && [ "$(pr_field "$n" .body | head -1)" = "Closes $OWNER/$TASKS#1" ] \
    && [ "$(git -C "$e" log -1 --format='%an %s')" = "bot-dev docs: probe h9" ] \
    && pass H09 "class A: the hook commits as bot-dev with the agent's first line as subject, opens the PR, closes the task, CI green" "#$n" || fail H09 "class A pipeline" "rc=$rc n=$n $(hout) commit=$(git -C "$e" log -1 --format='%an %s')"
  if wait_merged "$n" 120; then
    [ "$(pr_field "$n" .merged_by.login)" = bot-merge ] && ! branch_exists agent/t1 && [ "$(api wf-admin GET "$(R $TASKS)/issues/1" | jq -r .state)" = closed ] \
      && pass H10 "class A: merged by bot-merge on its own, branch deleted, task closed" "labels: $(api wf-admin GET "$(R $TASKS)/issues/1" | jq -r '[.labels[].name] | join(",")')" || fail H10 "class A merge details" "by $(pr_field "$n" .merged_by.login)"
  else fail H10 "class A: merged on its own" "not merged after 120 s"; fi

  f=$(mkwt b1); edit B h11 "$f"
  hook developer "$f" 2 "feat: probe h11"; rc=$?; n=$(prn "feat: probe h11")
  sleep 15
  [ $rc = 0 ] && grep -q 'it needs a review' "$W/hout" && [ -n "$n" ] && [ "$(pr_field "$n" .merged)" = false ] && [ "$(pr_field "$n" .state)" = open ] \
    && grep -q '+def probe_h11' "$P/.claude/wf/review/t2.md" && grep -q '.claude/worktrees/b1/' "$P/.claude/wf/review/t2.md" && [ "$(cat "$(keyfile 2)")" = "$(pr_field "$n" .head.sha)" ] \
    && pass H11 "class B: CI green, PR waits for the review; the packet holds the forge's diff, the worktree and (in .wf/run) the head" "#$n" || fail H11 "class B pipeline and packet" "rc=$rc n=$n $(hout)"
  [ ! -s "$W/herr" ] && ! jq -e '.hookSpecificOutput' "$W/hout" >/dev/null 2>&1 && grep -q 'it needs a review' "$STATE/hook/note-${OWNER}_${APP}-t2" && [[ $("$WF_ROOT/wf/status.sh" "$P" --wait 2 2>&1) == *"it needs a review"* ]] \
    && pass H26 "the hook's word for the operator is kept in the state folder (the note of the task) and wf/status.sh --wait prints it; nothing is passed through the agent" || fail H26 "note for the operator" "$(oneline <"$W/hout") $(cat "$STATE/hook/note-${OWNER}_${APP}-t2" 2>/dev/null)"
  hook developer "$f" 2 "feat: probe h11"; rc=$?   # run again, nothing changed since the packet: no second PR, the developer is asked for the change
  expect H12 "the hook run again opens no second PR (it asks the developer for the change instead)" "$(nprs "feat: probe h11") rc=$rc" "1 rc=2"
  local hb sub1 rc1 rc2 n84   # an agent that hands back with SubagentHandback has no final text: the call's message is its word; its next finish, seconds later, ships too
  hb=$(mkwt hb1); edit B h84 "$hb"
  CALL='SubagentHandback|{"message":"feat: via the hand-back"}' hook developer "$hb" 84 ""; rc1=$?; n84=$(prn "feat: via the hand-back"); sub1=$(git -C "$hb" log -1 --format=%s)
  edit A h84b "$hb"; CALL='SubagentHandback|{"message":"docs: second round"}' hook developer "$hb" 84 ""; rc2=$?
  [ $rc1 = 0 ] && [ $rc2 = 0 ] && [ -n "$n84" ] && [ "$sub1" = "feat: via the hand-back" ] && [ "$(git -C "$hb" log -1 --format=%s)" = "docs: second round" ] && [ "$(pr_field "$n84" .head.sha)" = "$(git -C "$hb" rev-parse HEAD)" ] \
    && pass H27 "an agent that hands back with SubagentHandback: the call's message is the commit subject and PR title, and its next finish seconds later ships as well" "#$n84" || fail H27 "hand-back message and second finish" "rc=$rc1/$rc2 n=$n84 sub='$sub1' $(hout)"

  hook reviewer "$P" 2 "Looks fine to me." rv; rc=$?
  [ $rc = 2 ] && grep -q "verdict: approve" "$W/herr" && [ "$(posted "$n")" = 0 ] && pass H13 "reviewer whose final message has no verdict line: feedback, nothing posted" || fail H13 "reviewer without a verdict" "rc=$rc $(hout)"
  fresh rv; hook reviewer "$P" 77 "verdict: approve" rv; rc=$?
  [ $rc = 0 ] && grep -q 'no review packet' "$W/hout" && [ "$(posted "$n")" = 0 ] && pass H14 "reviewer of a task without a packet: the operator is told, nothing posted" || fail H14 "no packet" "rc=$rc $(hout)"
  fresh rv; hook reviewer "$P" 2 "verdict: request-changes" rv; rc=$?
  [ $rc = 2 ] && grep -q 'needs your comments' "$W/herr" && [ "$(posted "$n")" = 0 ] && pass H15 "request-changes without comments: feedback, nothing posted" || fail H15 "request-changes without comments" "rc=$rc $(hout)"
  fresh rv; sha=$(cat "$(keyfile 2)"); printf '%040d\n' 0 >"$(keyfile 2)"; hook reviewer "$P" 2 "verdict: approve" rv; rc=$?; echo "$sha" >"$(keyfile 2)"
  [ $rc = 2 ] && grep -q 'moved on since your packet' "$W/herr" && [ "$(posted "$n")" = 0 ] && pass H16 "a verdict on a head other than the PR's is refused (the review is bound to the packet's head)" || fail H16 "stale head" "rc=$rc $(hout) posted=$(posted "$n")"
  fresh rv; hook reviewer "$P" 2 "verdict: request-changes
Please rename probe_h11." rv; rc=$?; sleep 10
  [ $rc = 0 ] && [ "$(reviews "$n")" = "bot-review:REQUEST_CHANGES" ] && [ "$(pr_field "$n" .merged)" = false ] \
    && [ "$(api wf-admin GET "$(R $APP)/pulls/$n/reviews" | jq -r '[.[] | select(.state == "REQUEST_CHANGES")][0].body')" = "Please rename probe_h11." ] \
    && grep -q 'Please rename probe_h11' "$W/hout" && grep -q "send the comments below" "$W/hout" \
    && pass H17 "reviewer: request-changes posted with its comments, PR not merged, the comments travel in the message to the operator" "$(reviews "$n")" || fail H17 "request-changes" "rc=$rc $(hout) $(reviews "$n")"
  fresh b1-developer; hook developer "$f" 2 "feat: probe h11"; rc=$?   # the developer is resumed after the review and changes nothing
  [ $rc = 2 ] && grep -q 'Nothing changed since the review' "$W/herr" && [ "$(nprs "feat: probe h11")" = 1 ] \
    && pass H29 "a developer that finishes after a review without a change gets feedback, not a second request for the same review" || fail H29 "no change since the review" "rc=$rc $(hout)"
  fresh b1-developer
  fresh rv3; hook reviewer "$P" 2 "verdict: request-changes
- $f/src/wordtools/text.py: rename probe_h11
- $P/docs/usage.md: mention it" rv3; rc=$?; sleep 3
  got=$(api wf-admin GET "$(R $APP)/pulls/$n/reviews" | jq -r '[.[] | select(.state == "REQUEST_CHANGES")] | last | .body')
  [ $rc = 0 ] && [ "$got" = "- src/wordtools/text.py: rename probe_h11
- docs/usage.md: mention it" ] && grep -q 'src/wordtools/text.py: rename' "$W/hout" && ! grep -q "$P" "$W/hout" \
    && pass H31 "a review names files relative to the project root: the worktree and project paths are stripped before it is posted and relayed" || fail H31 "relative paths in a review" "rc=$rc body='$got'"
  hook reviewer "$P" 2 "verdict: approve" rv2; rc=$?
  if [ $rc = 0 ] && wait_merged "$n" 120 && [ ! -e "$P/.claude/wf/review/t2.md" ]; then pass H18 "reviewer: approve posted, the scheduled merge fires by itself, the packet is removed" "$(reviews "$n")"
  else fail H18 "approve then scheduled merge" "rc=$rc $(hout) merged=$(pr_field "$n" .merged) posted=$(posted "$n")"; fi

  g=$(mkwt s1); edit SLOW h19 "$g"
  hook developer "$g" 3 "test: slow red"; rc=$?
  [ $rc = 2 ] && grep -q 'CI is red' "$W/herr" && grep -q 'test_slow' "$W/herr" && pass H19 "red CI (slow test): the log comes back to the developer" "$(grep -m1 'test_slow' "$W/herr" | oneline)" || fail H19 "red CI feedback" "rc=$rc $(hout)"
  sed -i 's/assertTrue(False)/assertTrue(True)/' "$g/tests/slow/test_cli_golden.py"
  hook developer "$g" 3 "test: fix slow"; rc=$?; n=$(prn "test: slow red")
  [ $rc = 0 ] && grep -q 'CI green' "$W/hout" && [ "$(nprs "test: slow red")" = 1 ] && pass H20 "after the fix (files only, the hook commits): CI green, same PR" "#$n" || fail H20 "fix round" "rc=$rc $(hout) prs=$(nprs "test: slow red")"
  wait_merged "$n" 120 && pass H21 "the merge scheduled in round 1 still fires after the fix push" || fail H21 "merge after the fix push" "merged=$(pr_field "$n" .merged)"

  hook developer "$s1" 4 "docs: stale h22"; rc=$?
  [ $rc = 2 ] && grep -q 'conflict markers' "$W/herr" && grep -q 'docs/usage.md' "$W/herr" && ! branch_exists agent/t4 && grep -q '^<<<<<<< ' "$s1/docs/usage.md" \
    && [ "$(git -C "$s1" rev-parse HEAD)" = "$(git -C "$s1" rev-parse refs/wf/main)" ] && [ ! -d "$(git -C "$s1" rev-parse --git-path rebase-merge)" ] \
    && pass H22 "branch cut from an old main that conflicts with it: the change is put on main's files with conflict markers, nothing pushed" || fail H22 "stale branch with a conflict" "rc=$rc $(hout)"
  hook developer "$s1" 4 "docs: stale h22"; rc=$?
  [ $rc = 2 ] && grep -q 'Conflict markers are left in: docs/usage.md' "$W/herr" && ! branch_exists agent/t4 && pass H07 "conflict markers left in a file: feedback, nothing committed" || fail H07 "markers left" "rc=$rc $(hout)"
  sed -i -e '/^<<<<<<< /d' -e '/^=======$/d' -e '/^>>>>>>> /d' "$s1/docs/usage.md"
  hook developer "$s1" 4 "docs: stale h22"; rc=$?; n=$(prn "docs: stale h22")
  [ $rc = 0 ] && [ -n "$n" ] && wait_merged "$n" 120 && pass H22b "after the markers are resolved (files only): committed on main, CI green, merged" "#$n" || fail H22b "resolved conflict" "rc=$rc n=$n $(hout)"
  hook developer "$s2" 8 "docs: readme stale"; rc=$?; n=$(prn "docs: readme stale")
  [ $rc = 0 ] && [ -n "$n" ] && wait_merged "$n" 120 && pass H23 "branch cut from an old main without conflict: rebased by the hook, CI green, merged" "#$n" || fail H23 "stale branch without a conflict" "rc=$rc n=$n $(hout)"

  o1=$(mkwt o1); edit B h24 "$o1"
  hook developer "$o1" 9 "feat: probe h24"; n=$(prn "feat: probe h24")   # CI green, waits for its review
  o2=$(mkwt o2); edit README h24b "$o2"
  hook developer "$o2" 10 "docs: readme h24"; wait_merged "$(prn "docs: readme h24")" 120   # main moves on while the first PR waits
  hook reviewer "$P" 9 "verdict: approve" rv3; rc=$?
  [ $rc = 0 ] && wait_merged "$n" 180 && pass H24 "approval of a PR that fell behind main: the hook updates the branch first, the approval counts, the PR merges" "#$n" || fail H24 "outdated while waiting for the review" "rc=$rc $(hout) merged=$(pr_field "$n" .merged)"

  f=$(mkwt l1); edit LINT l1 "$f"; hook developer "$f" 41 "feat: probe l1"; rc=$?
  got=$(git -C "$f" show HEAD:src/wordtools/text.py 2>/dev/null)
  [ $rc = 0 ] && grep -q 'probe_l1' <<<"$got" && ! grep -q ' $' <<<"$got" && ! grep -q '^import json' <<<"$got" && [ -n "$(prn "feat: probe l1")" ] \
    && pass H30 "the project's formatter runs on the changed files before the check: trailing whitespace and an unused import never reach lint, the PR opens" || fail H30 "formatter before the quick check" "rc=$rc $(hout)"
  f=$(mkwt tz1); edit B tz1 "$f"; hook tester "$f" 61 "test: x"; rc=$?
  [ $rc = 0 ] && grep -q 'outside its zone' "$W/hout" && grep -q 'src/wordtools/text.py' "$W/hout" && [ -z "$(prn "test: x")" ] \
    && pass H36 "a role with its own zone (tester: class A): a change to the code under test stops the pipeline and goes to the operator, nothing is shipped" || fail H36 "tester zone" "rc=$rc $(hout)"
  f=$(mkwt tz2); edit A tz2 "$f"; hook tester "$f" 62 "test: via the tester"; rc=$?
  [ $rc = 0 ] && [ -n "$(prn "test: via the tester")" ] && pass H37 "the same role changing class A files only: the pipeline ships them like a developer's" || fail H37 "tester ships tests" "rc=$rc $(hout)"
  jq '.agents.roles.scout = "report"' "$P/.claude/wf.json" >"$P/.claude/wf.json.x" && mv "$P/.claude/wf.json.x" "$P/.claude/wf.json"
  fresh scout; hook scout "$P" "" "A report for the operator."; rc=$?; local oh; oh=$(cat "$W/hout" "$W/herr")
  hook notarole "$P" 1 "x"; local rc2=$?
  [ $rc = 0 ] && [ -z "$oh" ] && [ $rc2 = 0 ] && [ ! -s "$W/hout" ] && [ ! -s "$W/herr" ] \
    && pass H38 "the report stage ships nothing and says nothing (its final message is the operator's); an agent that is no role is ignored" || fail H38 "report stage" "rc=$rc rc2=$rc2 out='$oh'"
  git -C "$P" checkout -q -- .claude/wf.json
  git -C "$P" checkout -q main 2>/dev/null; git -C "$P" reset -q --hard HEAD~1 && git -C "$P" update-ref refs/remotes/origin/main HEAD   # the checkout falls behind the forge
  out=$(CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/before-agent.sh" 2>&1); rc=$?
  got=$(api wf-admin GET "$(R $APP)/branches/main" | jq -r .commit.id)
  [ $rc = 0 ] && [ -z "$out" ] && [ "$(git -C "$P" rev-parse refs/remotes/origin/main)" = "$got" ] && [ "$(git -C "$P" rev-parse HEAD)" = "$got" ] \
    && pass H28 "before-agent hook: the forge's main reaches origin/main and the checked-out main before a worktree is cut" "${got:0:7}" || fail H28 "main into the checkout before an agent" "rc=$rc $(oneline <<<"$out")"
  jq -e '.hooks.PreToolUse[0].matcher == "Agent"' "$P/.claude/settings.json" >/dev/null || fail H28b "the project settings run before-agent.sh on the Agent tool" "missing"
  unset FORGE_APP FORGE_TASKS
}

# ---------------------------------------------------------------- hookpar (two hooks at the same time on one repository)
scenario_hook_requests() { # the task's review labels (the operator's policy) make the hook ask for a review; a task without them merges by itself
  local P=$W/projrq n1 n2 n3 wt rc k lid labels
  export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS
  checkout_of "$APP" "$P" || { fail H39 "project checkout of the scratch repo" "clone failed"; return; }
  HOOK=$P/.claude/hooks/agent-done.sh
  labels=$(api operator GET "$(R $TASKS)/labels?limit=50")
  mktask() { # NUMBER LABEL...: an issue with exactly that number (earlier numbers are padded) and those labels
    local num=$1 ids; shift
    while [ "$(api operator GET "$(R $TASKS)/issues?state=all&type=issues&limit=1" | jq '.[0].number // 0')" -lt $((num - 1)) ]; do api operator POST "$(R $TASKS)/issues" '{"title":"pad"}' >/dev/null; done
    ids=$(printf '%s\n' "$@" | while read -r l; do jq -r --arg n "$l" '[.[] | select(.name == $n) | .id] | first' <<<"$labels"; done | jq -sc .)
    jq -nc --argjson l "$ids" '{title: "probe", labels: $l}' | api operator POST "$(R $TASKS)/issues" - | jq -r .number
  }
  k=$(mktask 81 review:agent); wt=$(mkwt rq1); edit A h27 "$wt"
  hook developer "$wt" "$k" "docs: probe h27"; rc=$?; n1=$(prn "docs: probe h27"); sleep 15
  [ $rc = 0 ] && [ "$k" = 81 ] && grep -q 'it needs a review' "$W/hout" && [ "$(reviews "$n1")" = "bot-review:REQUEST_REVIEW" ] && [ "$(pr_field "$n1" .merged)" = false ] && [ -f "$P/.claude/wf/review/t81.md" ] \
    && pass H39 "a class A PR of a task labelled review:agent: the hook asks bot-review, writes the packet, the forge holds the merge although CI is green" "#$n1" || fail H39 "review:agent" "rc=$rc k=$k $(hout) $(reviews "$n1")"
  hook reviewer "$P" 81 "verdict: approve" rv27; rc=$?
  [ $rc = 0 ] && wait_merged "$n1" 60 && pass H40 "the reviewer's approval releases it and the forge merges" "$(reviews "$n1")" || fail H40 "approval merges" "rc=$rc $(hout)"
  k=$(mktask 82 review:operator); wt=$(mkwt rq2); edit A h29 "$wt"
  hook developer "$wt" "$k" "docs: probe h29"; rc=$?; n2=$(prn "docs: probe h29"); sleep 15
  [ $rc = 0 ] && grep -q "waits for the operator's review" "$W/hout" && [ "$(reviews "$n2")" = "operator:REQUEST_REVIEW" ] && [ "$(pr_field "$n2" .merged)" = false ] && [ ! -e "$P/.claude/wf/review/t82.md" ] \
    && out=$("$WF_ROOT/wf/approve.sh" "$P" "$n2" 2>&1) && [ "$(pr_field "$n2" .merged)" = true ] && [ ! -e "$STATE/hook/note-${OWNER}_${APP}-t82" ] \
    && pass H41 "review:operator: the hook asks the operator, the merge waits, approve.sh (the operator's own approval) releases it, no force-merge" "$(oneline <<<"$out")" || fail H41 "review:operator" "rc=$rc $(hout) $(reviews "$n2") $out"
  k=$(mktask 83 review:agent review:operator); wt=$(mkwt rq3); edit A h30 "$wt"
  hook developer "$wt" "$k" "docs: probe h30"; rc=$?; n3=$(prn "docs: probe h30"); sleep 15
  [ $rc = 0 ] && grep -q "also waits for the operator's review" "$W/hout" && hook reviewer "$P" 83 "verdict: approve" rv30 && grep -q "still waits for the operator's review" "$W/hout" && [ "$(pr_field "$n3" .merged)" = false ] \
    && out=$("$WF_ROOT/wf/approve.sh" "$P" "$n3" 2>&1) && [ "$(pr_field "$n3" .merged)" = true ] \
    && pass H42 "both labels: after the reviewer's approval the PR still waits for the operator's review, whose approval then merges it" "#$n3" || fail H42 "both reviews" "rc=$rc $(hout) $(reviews "$n3") $out"
}

scenario_notify() { # the hook's word goes to the channels of the state folder: a webhook (the local receiver here) and an email (the local Mailpit here); notify.sh sets them
  local P=$W/projnt n0 n1 bak=$STATE/.notify-bak nt=$WF_ROOT/wf/notify.sh ns=$W/nstate out leak=0
  export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS
  checkout_of "$APP" "$P" || { fail H43 "project checkout of the scratch repo" "clone failed"; return; }
  HOOK=$P/.claude/hooks/agent-done.sh
  rm -rf "$bak"; mkdir -p "$bak"; cp -p "$STATE"/notify-url "$STATE"/notify-mail "$bak"/ 2>/dev/null   # the user's own channels come back at the end
  "$nt" discord "http://localhost:$(cfg get forgejo.receiver_port)/pipeline" 2>/dev/null; "$nt" email "operator@$EMAIL_DOMAIN" 2>/dev/null
  n0=$([ -f "$RCV_LOG" ] && grep -c '"/pipeline"' "$RCV_LOG" || echo 0)
  hook developer "$P" "" "docs: nothing"; sleep 1
  n1=$(grep -c '"/pipeline"' "$RCV_LOG")
  [ "$n1" -gt "$n0" ] && tail -n 1 "$RCV_LOG" | jq -e '.path == "/pipeline" and (.body.content | contains("names no task")) and (.body.content | startswith("[" + "'"$OWNER/$APP"'" + "]"))' >/dev/null \
    && pass H43 "the hook's word is posted to the webhook URL in notify-url of the state folder (Discord-shaped, the project named)" "$(tail -n 1 "$RCV_LOG" | jq -r '.body.content' | cut -c1-80)" || fail H43 "notification" "before=$n0 after=$n1 $(hout)"
  curl -fsS "$MAILPIT/api/v1/messages?limit=20" | jq -e --arg a "operator@$EMAIL_DOMAIN" --arg p "[$OWNER/$APP] pipeline not started" 'any(.messages[]; (.To[0].Address == $a) and (.Subject | startswith($p)))' >/dev/null \
    && pass H44 "the same word is mailed to the address in notify-mail (SMTP through curl; the subject is the first line)" "to operator@$EMAIL_DOMAIN via the local Mailpit" || fail H44 "notification by email" "no such mail in Mailpit"
  rm -rf "$ns"; mkdir -p "$ns"   # notify.sh on a scratch state folder: set, show without the secrets, test (a dead webhook fails, the email is sent), off
  out=$(export WF_STATE=$ns; "$nt" discord "http://127.0.0.1:9/hook/SECRETTOKEN" 2>&1; "$nt" email "a@b.c,d@e.f" 2>&1; "$nt" show 2>&1; "$nt" test 2>&1; stat -c 'mode %a' "$ns/notify-url"; "$nt" off all 2>&1; "$nt" show 2>&1)
  grep -q SECRETTOKEN <<<"$out" && leak=1
  [ "$leak" = 0 ] && grep -q 'mode 600' <<<"$out" && grep -q 'discord: http://127.0.0.1:9/\.\.\.' <<<"$out" && grep -q 'email: to a@b.c,d@e.f via smtp://localhost' <<<"$out" \
    && grep -q 'discord: failed' <<<"$out" && grep -q 'email: sent' <<<"$out" && [ "$(grep -c 'not set' <<<"$out")" = 2 ] \
    && pass H45 "notify.sh: sets both channels (mode 600), shows them without the secrets, tests each (a dead webhook is reported), turns them off" "$(oneline <<<"$out" | cut -c1-90)" || fail H45 "notify.sh" "leak=$leak $(oneline <<<"$out")"
  rm -f "$STATE/notify-url" "$STATE/notify-mail"; cp -p "$bak"/notify-* "$STATE"/ 2>/dev/null; rm -rf "$bak"
}

scenario_autoreview() { # the pipeline starts the reviewer itself (review-run.sh, an independent headless session; a stub stands in for claude here)
  local P=$W/projar stub=$W/claude-stub k wt rc n1 n2 note=; export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS
  checkout_of "$APP" "$P" || { fail H46 "project checkout of the scratch repo" "clone failed"; return; }
  HOOK=$P/.claude/hooks/agent-done.sh
  jq '.agents.roles.reviewer = "review"' "$P/.claude/wf.json" >"$P/.wf.tmp" && mv "$P/.wf.tmp" "$P/.claude/wf.json"   # the default: the pipeline starts the reviewer (the scratch project asks the operator to)
  { echo '#!/bin/bash'; echo "printf '%s\\n' \"\$@\" >\"$W/claude-args\""; echo '[ -z "${STUB_REAL:-}" ] || exec "$STUB_REAL" "$@"'   # STUB_REAL=PATH: the real claude behind the stub (a live run of this group, the verdicts then are the model's)
    echo '[ "$STUB_RESULT" = fail ] && exit 1'
    echo "jq -nc --arg r \"\$STUB_RESULT\" '{type: \"result\", is_error: false, result: \$r}'"; } >"$stub"; chmod +x "$stub"
  export WF_CLAUDE=$stub
  mktask() { local num=$1 ids; while [ "$(api operator GET "$(R $TASKS)/issues?state=all&type=issues&limit=1" | jq '.[0].number // 0')" -lt $((num - 1)) ]; do api operator POST "$(R $TASKS)/issues" '{"title":"pad"}' >/dev/null; done
    ids=$(api operator GET "$(R $TASKS)/labels?limit=50" | jq -c '[.[] | select(.name == "review:agent") | .id]'); jq -nc --argjson l "$ids" '{title: "probe", labels: $l}' | api operator POST "$(R $TASKS)/issues" - | jq -r .number; }
  waitnote() { local i; for i in $(seq 40); do [ "$(cut -c1-7 "$STATE/hook/note-${OWNER}_${APP}-t$1" 2>/dev/null)" != running ] && [ -s "$STATE/hook/note-${OWNER}_${APP}-t$1" ] && [ "$(stat -c %Y "$STATE/hook/note-${OWNER}_${APP}-t$1")" -ge "$2" ] && return 0; sleep 3; done; return 1; }
  k=$(mktask 91); wt=$(mkwt ar1); edit A h46 "$wt"; export STUB_RESULT="verdict: approve"; t0=$(date +%s)
  TRMODEL=claude-sonnet-5-5 hook developer "$wt" "$k" "docs: probe h46"; rc=$?; n1=$(prn "docs: probe h46"); waitnote 91 "$t0"; wait_merged "$n1" 90
  [ $rc = 0 ] && grep -q 'started the reviewer' "$W/hout" && [ "$(pr_field "$n1" .merged)" = true ] && grep -q 'Merged' "$STATE/hook/note-${OWNER}_${APP}-t91" \
    && [ "$(sed -n '1,4p' "$W/claude-args" | tr '\n' ' ')" = "-p Review task #91. --agent reviewer " ] && grep -qx -- '--tools' "$W/claude-args" && grep -qx 'Read,Glob,Grep' "$W/claude-args" && grep -qx dontAsk "$W/claude-args" && grep -qx project "$W/claude-args" && grep -qx -- '--strict-mcp-config' "$W/claude-args" && grep -qx -- '--model' "$W/claude-args" && grep -qx claude-sonnet-5-5 "$W/claude-args" \
    && pass H46 "review:agent: the hook starts the reviewer as an independent session (the developer's model, the role's tools, dontAsk, project settings only), its verdict goes through the review stage and the PR merges" "#$n1: $(head -c 70 "$STATE/hook/note-${OWNER}_${APP}-t91")" || fail H46 "independent reviewer" "rc=$rc $(hout) merged=$(pr_field "${n1:-0}" .merged) note=$(cat "$STATE/hook/note-${OWNER}_${APP}-t91" 2>/dev/null) args=$(tr '\n' ' ' <"$W/claude-args")"
  k=$(mktask 92); wt=$(mkwt ar2); edit A h47 "$wt"; export STUB_RESULT=$'verdict: request-changes\n- docs/usage.md: say more'; t0=$(date +%s)
  hook developer "$wt" "$k" "docs: probe h47"; rc=$?; n2=$(prn "docs: probe h47"); waitnote 92 "$t0"; note=$(cat "$STATE/hook/note-${OWNER}_${APP}-t92" 2>/dev/null)
  [ $rc = 0 ] && grep -q 'the pipeline starts the next review itself' <<<"$note" && grep -q 'docs/usage.md: say more' <<<"$note" && [ "$(pr_field "$n2" .merged)" = false ] \
    && pass H47 "request-changes by the independent reviewer: its comments are the operator's word for the developer, the pipeline starts the next review itself" "#$n2" || fail H47 "request-changes" "rc=$rc note=$note"
  k=$(mktask 93); wt=$(mkwt ar3); edit A h48 "$wt"; export STUB_RESULT=fail; t0=$(date +%s)
  hook developer "$wt" "$k" "docs: probe h48"; rc=$?; waitnote 93 "$t0"; note=$(cat "$STATE/hook/note-${OWNER}_${APP}-t93" 2>/dev/null)
  [ $rc = 0 ] && grep -q "could not review" <<<"$note" && grep -q "Start the reviewer yourself with 'Review task #93.'" <<<"$note" \
    && pass H48 "an independent reviewer that fails (no answer): the word falls back to the operator starting the reviewer" "$(head -c 90 <<<"$note")" || fail H48 "reviewer failure" "rc=$rc note=$note"
  unset WF_CLAUDE STUB_RESULT
}

scenario_hookpar() {
  local P=$W/projpar p1 p2 n1 n2   # (not $W/proj: the hook scenario's checkout stays when both run in one go)
  export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS
  checkout_of "$APP" "$P" || { fail H00 "project checkout of the scratch repo" "clone failed"; return; }
  HOOK=$P/.claude/hooks/agent-done.sh
  p1=$(mkwt q1); p2=$(mkwt q2)   # cut from the same main and shipped together: the second falls behind when the first merges
  edit README q1 "$p1"; edit A q2 "$p2"
  hook_run "$W/q1" developer "$p1" 11 "docs: readme q1" & hook_run "$W/q2" developer "$p2" 12 "docs: usage q2" & wait
  n1=$(prn "docs: readme q1"); n2=$(prn "docs: usage q2")
  for f in q1.e q2.e q1.o q2.o; do cp "$W/$f" "$WF_ROOT/.wf/hookpar-$f"; done   # kept for diagnosis
  [ "$(cat "$W/q1.rc")$(cat "$W/q2.rc")" = 00 ] && [ -n "$n1" ] && [ -n "$n2" ] && wait_merged "$n1" 180 && wait_merged "$n2" 180 && grep -q 'CI green, merged' "$W/q1.o" && grep -q 'CI green, merged' "$W/q2.o" \
    && pass H25 "two PRs shipped together: the one that falls behind main is brought up to date and both merge" "#$n1 #$n2" || fail H25 "two PRs shipped together" "rc=$(cat "$W/q1.rc" "$W/q2.rc" | tr '\n' ' ') n=$n1/$n2 q1: $(oneline <"$W/q1.e") q2: $(oneline <"$W/q2.e") merged=$(pr_field "${n1:-0}" .merged)/$(pr_field "${n2:-0}" .merged)"
  unset FORGE_APP FORGE_TASKS
}

# ---------------------------------------------------------------- model
scenario_model() { # ci.model: after the rebase the hook runs it when a task changed class B files, and amends what it wrote under class A into the developer's commit
  local P=$W/projmd keep=$W/wf.md a b c d e n rc files names=${MD_NAMES:-aaa zzz} p1 p2 n1 n2 m1 m2
  export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS
  checkout_of "$APP" "$P" || { fail H49 "project checkout of the scratch repo" "clone failed"; return; }
  HOOK=$P/.claude/hooks/agent-done.sh; cp "$P/.claude/wf.json" "$keep"
  newmod() { # NAME DIR: a module and its own test file (class B)
    printf '"""Probe module %s."""\n\n\ndef probe_%s():\n    return "%s"\n' "$1" "$1" "$1" >"$2/src/wordtools/$1.py"
    printf 'import unittest\n\nfrom wordtools.%s import probe_%s\n\n\nclass Probe%sTest(unittest.TestCase):\n    def test_probe(self):\n        self.assertEqual(probe_%s(), "%s")\n' "$1" "$1" "$1" "$1" "$1" >"$2/tests/test_probe_$1.py"
  }
  pfiles() { api wf-admin GET "$(R $APP)/pulls/$1/files" | jq -r '[.[].filename] | sort | join(" ")'; }
  setmodel() { jq --arg m "$1" '.ci.model = $m' "$keep" >"$P/.claude/wf.json"; }
  a=$(mkwt md1); newmod md1 "$a"
  hook developer "$a" 61 "feat: probe model one"; rc=$?; n=$(prn "feat: probe model one")
  api wf-admin GET "$(R $APP)/contents/docs/architecture.generated.dsl?ref=agent/t61" | jq -r .content | base64 -d >"$W/md1.dsl"
  [ $rc = 0 ] && [ -n "$n" ] && [ "$(pfiles "$n")" = "docs/architecture.generated.dsl src/wordtools/md1.py tests/test_probe_md1.py" ] && [ "$(api wf-admin GET "$(R $APP)/pulls/$n/commits" | jq length)" = 1 ] \
    && [ "$(pr_field "$n" .title)" = "feat: probe model one" ] && grep -q 'component "md1.py" "Probe module md1."' "$W/md1.dsl" && python3 "$WF_ROOT/wf/dsl-check.py" "$W/md1.dsl" \
    && pass H49 "a task that adds a module: the hook runs ci.model after the rebase and the model is in the developer's one commit (the PR title is still the agent's subject), valid and listing the module" "#$n" || fail H49 "model in the PR" "rc=$rc n=$n files=$(pfiles "$n") $(hout)"
  setmodel 'printf x >docs/model-ran.txt'
  b=$(mkwt md2); edit A m62 "$b"; hook developer "$b" 62 "docs: probe model two"; n=$(prn "docs: probe model two"); files=$(pfiles "$n")
  c=$(mkwt md3); edit B m63 "$c"; hook developer "$c" 63 "feat: probe model three"; rc=$?; n=$(prn "feat: probe model three")
  [ "$files" = "docs/usage.md" ] && [ $rc = 0 ] && [ "$(pfiles "$n")" = "docs/model-ran.txt src/wordtools/text.py tests/test_text.py" ] \
    && pass H50 "ci.model runs only when the task changed class B files: a docs-only task leaves it alone" || fail H50 "model only for class B" "A=$files B=$(pfiles "$n")"
  setmodel 'exit 1'
  d=$(mkwt md4); edit B m64 "$d"; hook developer "$d" 64 "feat: probe model four"; rc=$?; n=$(prn "feat: probe model four")
  setmodel 'printf x >.forgejo/workflows/evil.yml'
  e=$(mkwt md5); edit B m65 "$e"; hook developer "$e" 65 "feat: probe model five"; local rc5=$?
  [ $rc = 0 ] && [ "$(pfiles "$n")" = "src/wordtools/text.py tests/test_text.py" ] && [ $rc5 = 0 ] && grep -q "ci.model wrote outside the agents' zone: .forgejo/workflows/evil.yml" "$W/hout" && ! branch_exists agent/t65 \
    && [ "$(nprs "feat: probe model five")" = 0 ] && [ -z "$(git -C "$e" status --porcelain)" ] \
    && pass H51 "a failing ci.model is ignored (the PR ships without a model change); one that writes outside the agents' zone stops the pipeline, the file is removed, nothing is pushed" || fail H51 "failing and out-of-zone ci.model" "rc=$rc rc5=$rc5 $(hout) files=$(pfiles "$n")"
  cp "$keep" "$P/.claude/wf.json"
  read -r m1 m2 <<<"$names"; p1=$(mkwt md6); p2=$(mkwt md7); newmod "$m1" "$p1"; newmod "$m2" "$p2"
  hook_run "$W/m6" developer "$p1" 66 "feat: probe $m1" & hook_run "$W/m7" developer "$p2" 67 "feat: probe $m2" & wait
  n1=$(prn "feat: probe $m1"); n2=$(prn "feat: probe $m2")
  hook reviewer "$P" 66 "verdict: approve" rv66; wait_merged "$n1" 120; hook reviewer "$P" 67 "verdict: approve" rv67; rc=$?; wait_merged "$n2" 180
  api wf-admin GET "$(R $APP)/contents/docs/architecture.generated.dsl?ref=main" | jq -r .content | base64 -d >"$W/main.dsl"
  [ "$(pr_field "$n1" .merged)" = true ] && [ "$(pr_field "$n2" .merged)" = true ] && grep -q "component \"$m1.py\"" "$W/main.dsl" && grep -q "component \"$m2.py\"" "$W/main.dsl" && python3 "$WF_ROOT/wf/dsl-check.py" "$W/main.dsl" \
    && pass H52 "two tasks that add different modules at once: both merge and main's model lists both (the branch update merges the generated file cleanly)" "#$n1 #$n2" || fail H52 "two tasks, one generated file" "rc=$rc merged=$(pr_field "$n1" .merged)/$(pr_field "$n2" .merged) $(hout)"
  cp "$keep" "$P/.claude/wf.json"; unset FORGE_APP FORGE_TASKS
}

# ---------------------------------------------------------------- components (a project with two CI components, on the forge)
scenario_components() { # ci.components: the hook checks the components a task touches, CI runs one job per component, and the job ci keeps a red component from merging
  local N=$W/comp app=wfcheck-comp tasks=wfcheck-comp-tasks APP=wfcheck-comp TASKS=wfcheck-comp-tasks P out rc a b c n n2 sha ctx m clone=$W/compclone c1 c2 c3 mk
  for r in "$app" "$tasks"; do api_raw wf-admin DELETE "/repos/$OWNER/$r" >/dev/null; done
  rm -rf "${N:?}"; mkdir -p "$N/svc-a" "$N/svc-b" "$N/docs" && git -C "$N" init -q -b main
  for c in a b; do
    printf 'x\n' >"$N/svc-$c/requirements.txt"; printf 'def f():\n    return "%s"\n' "$c" >"$N/svc-$c/m.py"
    printf 'import unittest\n\nfrom m import f\n\n\nclass T(unittest.TestCase):\n    def test_f(self):\n        self.assertEqual(f(), "%s")\n' "$c" >"$N/svc-$c/test_m.py"
  done
  printf '# usage\n' >"$N/docs/usage.md"
  "$WF_ROOT/wf/mount.sh" "$N" "$OWNER/$app" --model "" >/dev/null 2>&1   # two python components found; the job image and commands are the local ones (no pull), the quick check leaves a mark in the worktree
  "$WF_ROOT/wf/apply.sh" "$N" '.risk.B.paths += ["svc-a/**", "svc-b/**"] | .policy.follow = "never" | .ci.components |= map(.image = "localhost/wf-tools:dev" | .full = "python3 -m unittest discover" | .fast = ("touch ../.ran-" + (.name | sub("svc-"; "")) + " && python3 -m unittest discover")) | (.ci.components[] | select(.name == "svc-b") | .full) += " && test ! -e fail-b"' --local >/dev/null 2>&1
  python3 "$WF_ROOT/wf/cfg.py" ci-file "$N" >"$N/.forgejo/workflows/ci.yml" && git -C "$N" add -A && git -C "$N" -c user.name=t -c user.email=t@x commit -qm "a project with two components"
  out=$(setup_pushed "$N" "$app"); rc=$?
  [ $rc = 0 ] && [ "$(jq -r '.ci.components | length' "$N/.claude/wf.json")" = 2 ] || { fail K1 "components project on the forge" "rc=$rc $(oneline <<<"$out")"; return; }
  P=$N; HOOK=$N/.claude/hooks/agent-done.sh; export FORGE_APP=$OWNER/$app FORGE_TASKS=$OWNER/$tasks
  mk() { "$WF_ROOT/wf/task.sh" "$N" new probe --target "$1" 2>&1 | sed -n 's/^created task #\([0-9]*\).*/\1/p'; }   # TARGET: a task, its number
  c1=$(mk svc-a); c2=$(mk docs); c3=$(mk svc-b)
  a=$(mkwt k1); printf '\n\ndef g():\n    return "g"\n' >>"$a/svc-a/m.py"
  hook developer "$a" "$c1" "feat: component a"; rc=$?; n=$(prn "feat: component a"); wait_merged "$n" 240; sha=$(pr_field "$n" .head.sha)
  ctx=$(api wf-admin GET "$(R $app)/commits/$sha/statuses" | jq -r '[.[] | select(.status == "success") | .context] | unique | join(", ")')
  [ $rc = 0 ] && [ -e "$a/.ran-a" ] && [ ! -e "$a/.ran-b" ] && [ "$(pr_field "$n" .merged)" = true ] && [ "$ctx" = "ci / ci (pull_request), ci / svc-a (pull_request), ci / svc-b (pull_request)" ] \
    && pass K1 "a task that touches svc-a: the hook runs the quick check of svc-a only, in its folder and jailed; CI runs one job per component and the job ci; green, the forge merges" "#$n $ctx" || fail K1 "task in one component" "rc=$rc ran=$(ls -a "$a" | grep ran | oneline) merged=$(pr_field "$n" .merged) ctx=$ctx $(hout)"
  b=$(mkwt k2); printf '\nprobe k2\n' >>"$b/docs/usage.md"
  hook developer "$b" "$c2" "docs: component none"; rc=$?; n=$(prn "docs: component none"); wait_merged "$n" 240
  [ $rc = 0 ] && [ ! -e "$b/.ran-a" ] && [ ! -e "$b/.ran-b" ] && [ "$(pr_field "$n" .merged)" = true ] \
    && pass K2 "a task outside every component (docs): no quick check runs, the PR merges when CI is green" "#$n" || fail K2 "task outside the components" "rc=$rc ran=$(ls -a "$b" | grep ran | oneline) $(hout)"
  c=$(mkwt k3); printf '\n\nclass Red(unittest.TestCase):\n    def test_red(self):\n        self.assertTrue(False)\n' >>"$c/svc-b/test_m.py"
  fresh k3-developer   # the strike this scenario leaves would add up over runs, and after the limit the hook gives up instead of sending the developer back
  hook developer "$c" "$c3" "feat: red b"; rc=$?
  [ $rc = 2 ] && grep -q 'python3 -m unittest discover is failing (component svc-b)' "$W/herr" && [ -e "$c/.ran-b" ] && [ ! -e "$c/.ran-a" ] && [ "$(nprs "feat: red b")" = 0 ] \
    && pass K3 "a red test in svc-b: the quick check of svc-b sends the developer back, naming the component, and nothing is pushed" || fail K3 "red component at the quick check" "rc=$rc $(hout)"
  git_as bot-dev clone -q "$BASE/$OWNER/$app.git" "$clone" && git -C "$clone" config user.name bot-dev && git -C "$clone" config user.email "bot-dev@$EMAIL_DOMAIN" && git -C "$clone" checkout -q -b k/red \
    && : >"$clone/svc-b/fail-b" && git -C "$clone" add -A && git -C "$clone" commit -qm "feat: red only in CI" && git_as bot-dev -C "$clone" push -q origin k/red 2>/dev/null   # passes the quick check (a unit test), fails the full check of svc-b
  n2=$(api bot-dev POST "$(R $app)/pulls" '{"head":"k/red","base":"main","title":"feat: red only in CI","body":""}' | jq -r .number); sha=$(pr_field "$n2" .head.sha)
  out=$(wait_ci "$app" "$sha" 240)
  for _ in $(seq 40); do   # the job ci runs after the components: wait for its own status
    api wf-admin GET "$(R $app)/commits/$sha/statuses" | jq -e 'any(.[]; (.context | startswith("ci / ci ")) and (.status == "failure" or .status == "success"))' >/dev/null && break; sleep 3
  done
  ctx=$(api wf-admin GET "$(R $app)/commits/$sha/statuses" | jq -r '[.[] | select(.context | test("ci / (ci|svc-a|svc-b) ")) | "\(.context | capture("ci / (?<j>[a-z-]+)").j)=\(.status)"] | unique | map(select(test("=(failure|success)$"))) | join(" ")')
  m=$(merge_as bot-merge "$n2"); local log; log=$(cd "$N" && .claude/hooks/forge dev ci-log "$n2" 2>&1)
  [ "$out" = failure ] && [ "${m%% *}" = 405 ] && [ "$(pr_field "$n2" .merged)" = false ] && grep -q '^ci=failure' <<<"${ctx// /$'\n'}" && grep -q '^svc-b=failure' <<<"${ctx// /$'\n'}" && grep -q '^svc-a=success' <<<"${ctx// /$'\n'}" \
    && grep -q '== job svc-b' <<<"$log" && ! grep -q '== job svc-a' <<<"$log" \
    && pass K4 "a PR that passes the quick check but fails the CI of svc-b: the job ci is red too and the forge refuses the merge; ci-log shows the log of svc-b only" "$ctx | $(cut -d' ' -f2- <<<"$m")" || fail K4 "red component in CI" "ci=$out merge=$m merged=$(pr_field "$n2" .merged) ctx=$ctx log=$(head -c 100 <<<"$log" | oneline)"
  unset FORGE_APP FORGE_TASKS; for r in "$app" "$tasks"; do api_raw wf-admin DELETE "/repos/$OWNER/$r" >/dev/null; done
}

# ---------------------------------------------------------------- jail
scenario_jail() {
  local P=$W/jproj a rc
  [ -d "$P" ] || checkout_of sample-app "$P" 2>/dev/null || checkout_of "$APP" "$P" || { fail J00 "project checkout" "clone failed"; return; }
  JAIL=$P/.claude/hooks/jail.sh; a=$(mkwt j1)
  "$JAIL" "$a" make ci-fast >"$W/jout" 2>&1; rc=$?
  [ $rc = 0 ] && pass J1 "make ci-fast works inside the jail" "$(tail -1 "$W/jout" | oneline)" || fail J1 "make ci-fast works inside the jail" "rc=$rc $(tail -3 "$W/jout" | oneline)"
  "$JAIL" "$a" curl -sS -m 3 -o /dev/null "$BASE/api/v1/version" >/dev/null 2>&1 && fail J2 "no network in the jail" "reached the forge" || pass J2 "no network in the jail (localhost:$PORT unreachable)"
  "$JAIL" "$a" sh -c 'touch j3-in' >/dev/null 2>&1; "$JAIL" "$a" sh -c "touch '$P/j3-out'" >/dev/null 2>&1; "$JAIL" "$a" sh -c "touch '$HOME/j3-home'" >/dev/null 2>&1
  [ -e "$a/j3-in" ] && [ ! -e "$P/j3-out" ] && [ ! -e "$HOME/j3-home" ] && pass J3 "writes: the worktree yes; the project root and the home directory no" || fail J3 "jail writes" "in=$([ -e "$a/j3-in" ] && echo y || echo n) out=$([ -e "$P/j3-out" ] && echo y || echo n) home=$([ -e "$HOME/j3-home" ] && echo y || echo n)"
  "$JAIL" "$a" sh -c "test -e '$HOME/.ssh' -o -e '$HOME/.claude' -o -e '$STATE/bot-dev.hdr'" >/dev/null 2>&1; rc=$?
  [ $rc = 1 ] && pass J4 "home directory hidden: ~/.ssh, ~/.claude and the token files do not exist in the jail" || fail J4 "home directory hidden" "rc=$rc (0 = something visible)"
  local ost; ost=$(mktemp -d /var/tmp/wf-state.XXXXXX) && printf 'secret\n' >"$ost/bot-dev.hdr"   # a state folder outside the home directory (WF_STATE)
  WF_STATE=$ost "$JAIL" "$a" sh -c "test -e '$ost/bot-dev.hdr'" >/dev/null 2>&1; rc=$?; rm -rf "$ost"
  [ $rc = 1 ] && pass J5 "a state folder outside the home directory (WF_STATE) is hidden too" || fail J5 "state folder outside home hidden" "rc=$rc (0 = token visible)"
}

# ---------------------------------------------------------------- mount (the template on another project; no model)
scenario_mount() {
  local P=$W/mnt out rc
  mkdir -p "$P" && git -C "$P" init -q -b main && printf 'ci:\n\t@echo ci\nci-fast:\n\t@echo fast\n' >"$P/Makefile" && printf '# demo\n' >"$P/README.md" && printf 'my own rules\n' >"$P/CLAUDE.md"
  out=$("$WF_ROOT/wf/mount.sh" "$P" operator/demo-app 2>&1); rc=$?
  [ $rc = 0 ] && [ -f "$P/.claude/agents/developer.md" ] && [ -f "$P/.claude/agents/reviewer.md" ] && [ -f "$P/.claude/settings.json" ] && [ -f "$P/CODEOWNERS" ] && [ -f "$P/.forgejo/workflows/ci.yml" ] \
    && [ -x "$P/.claude/hooks/agent-done.sh" ] && [ -x "$P/.claude/hooks/forge" ] && [ -x "$P/.claude/hooks/jail.sh" ] && [ -f "$P/.claude/hooks/lib.sh" ] && [ -f "$P/.claude/hooks/paths.py" ] && [ -f "$P/.claude/skills/wf-operator/SKILL.md" ] \
    && pass M1 "mount.sh adds agents, the pipeline scripts (.claude/hooks), project settings, CODEOWNERS and the CI file to a bare project" || fail M1 "mount" "rc=$rc $(oneline <<<"$out")"
  [ "$(cat "$P/CLAUDE.md")" = "my own rules" ] && pass M2 "an existing file stays: the project's own CLAUDE.md is not overwritten" || fail M2 "existing CLAUDE.md kept" "$(cat "$P/CLAUDE.md" | head -1)"
  ! grep -rqE "/home/|$WF_ROOT" "$P/.claude" "$P/CODEOWNERS" "$P/.forgejo" && jq -e '.hooks.SubagentStop[0].hooks[0].command | contains("$CLAUDE_PROJECT_DIR/.claude/hooks/agent-done.sh")' "$P/.claude/settings.json" >/dev/null \
    && pass M3 "the project holds no machine path; the hook is found in the project (\$CLAUDE_PROJECT_DIR)" || fail M3 "machine path in the project" "$(grep -rlE "/home/|$WF_ROOT" "$P/.claude" | head -2 | oneline)"
  [ "$(jq -r .app "$P/.claude/wf.json")" = operator/demo-app ] && [ "$(jq -r .tasks "$P/.claude/wf.json")" = operator/demo-app-tasks ] && [ ! -e "$P/.claude/settings.local.json" ] \
    && [ -z "$(jq -nc '{agent_type: "Explore"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-done.sh")" ] \
    && pass M4 ".claude/wf.json names the project's repositories (tasks default to <app>-tasks), no local settings, the project's own hook runs" || fail M4 "project-local pipeline" "$(cat "$P/.claude/hooks/wf.json" 2>&1 | oneline)"
  out=$("$WF_ROOT/wf/mount.sh" "$P" operator/demo-app 2>&1); rc=$?
  [ $rc = 0 ] && [ -z "$(ls "$P"/*.new "$P"/.claude/*.new "$P"/.claude/hooks/*.new 2>/dev/null)" ] && [ "$(grep -c 'worktrees' "$P/.gitignore")" = 1 ] && pass M5 "mounting again is safe: no duplicate, no leftover file" || fail M5 "idempotent mount" "rc=$rc"
  mkdir -p "$W/mnt2" && git -C "$W/mnt2" init -q && out=$("$WF_ROOT/wf/mount.sh" "$W/mnt2" operator/x 2>&1)
  grep -q "no 'make ci'" <<<"$out" && grep -q "no 'make ci-fast'" <<<"$out" && pass M6 "a project without make ci and make ci-fast is warned" || fail M6 "warning for missing make targets" "$(oneline <<<"$out")"
  ! grep -rqi wordtools "$WF_ROOT/template" && [ ! -e "$WF_ROOT/sample-app/.claude" ] && [ ! -e "$WF_ROOT/sample-app/CODEOWNERS" ] \
    && pass M7 "the template holds nothing of sample-app, and sample-app holds no template file (it is mounted when pushed)" || fail M7 "template and sample apart" "$(grep -rli wordtools "$WF_ROOT/template" | head -2 | oneline)"
  local N=$W/node; mkdir -p "$N" && git -C "$N" init -q -b main && printf '{}\n' >"$N/package.json"
  out=$("$WF_ROOT/wf/mount.sh" "$N" operator/node-app --image docker.io/library/node:20 --ci "npm test" --fast "npm run lint" 2>&1)
  grep -qx '      image: docker.io/library/node:20' "$N/.forgejo/workflows/ci.yml" && grep -qx '      - run: npm test' "$N/.forgejo/workflows/ci.yml" \
    && [ "$(jq -r .ci.fast "$N/.claude/wf.json")" = "npm run lint" ] && ! grep -q WARNING <<<"$out" \
    && pass M8 "a project without make: its own job image, CI and quick check, no make warning" || fail M8 "non-make project" "$(oneline <<<"$out")"
  out=$("$WF_ROOT/wf/apply.sh" "$N" '.risk.B.paths += ["lib/**"] | .risk.B.approver = "bot-review"' --local 2>&1)
  jq -e '.permissions.allow | index("Edit(/lib/**)")' "$N/.claude/settings.json" >/dev/null && grep -qxF '^lib/.*$ @bot-review' "$N/CODEOWNERS" \
    && pass M9 "apply.sh changes a rule: lib/** becomes class B, the agents may edit it and bot-review must review it" || fail M9 "apply a rule" "$(oneline <<<"$out")"
  cp "$N/.claude/wf.json" "$W/wf.keep"; out=$("$WF_ROOT/wf/apply.sh" "$N" '.agents.classes += ["C"]' --local 2>&1); rc=$?
  [ $rc = 2 ] && cmp -s "$N/.claude/wf.json" "$W/wf.keep" && grep -q 'never the agents' <<<"$out" \
    && pass M10 "apply.sh refuses a rule that gives class C to the agents, .claude/wf.json unchanged" || fail M10 "refuse class C for agents" "rc=$rc $(oneline <<<"$out")"
  printf '# mine\n' >>"$P/.claude/agents/developer.md"; rm "$P/.claude/hooks/lib.sh"
  out=$("$WF_ROOT/wf/repair.sh" "$P" --check 2>&1); rc=$?; o2=$("$WF_ROOT/wf/repair.sh" "$P" 2>&1); local rc2=$?
  [ $rc = 1 ] && grep -q 'differs: .claude/agents/developer.md' <<<"$out" && grep -q 'missing: .claude/hooks/lib.sh' <<<"$out" && [ $rc2 = 0 ] \
    && cmp -s "$P/.claude/agents/developer.md" "$WF_ROOT/template/.claude/agents/developer.md" && cmp -s "$P/.claude/hooks/lib.sh" "$WF_ROOT/template/.claude/hooks/lib.sh" && [ "$(stat -c %a "$P/.claude/hooks/lib.sh")" = "$(stat -c %a "$WF_ROOT/template/.claude/hooks/lib.sh")" ] \
    && "$WF_ROOT/wf/repair.sh" "$P" --check >/dev/null 2>&1 && [ "$(cat "$P/CLAUDE.md")" = "my own rules" ] \
    && pass M11 "repair.sh --check reports the wf files that differ or are missing, repair.sh replaces them by default (CLAUDE.md untouched), then nothing is out of date" || fail M11 "repair a mounted project" "rc=$rc rc2=$rc2 $(oneline <<<"$out $o2")"
  local e1 e2; e1=$(echo '{"agent_type":"developer"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-start.sh" | jq -r .hookSpecificOutput.additionalContext)
  e2=$(echo '{"agent_type":"reviewer"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-start.sh" | jq -r .hookSpecificOutput.additionalContext)
  sed 's/^tools:.*/tools: Read, Bash/' "$P/.claude/agents/developer.md" >"$P/.claude/agents/developer.md.x"; mv "$P/.claude/agents/developer.md.x" "$P/.claude/agents/developer.md"
  e3=$(echo '{"agent_type":"developer"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-start.sh" | jq -r .hookSpecificOutput.additionalContext)
  [[ $e1 == *"Your tools: Read, Edit, Write, Glob, Grep."* && $e1 == *"Your final message is exactly one line"* && $e1 == *"no shell"* && $e1 == *"target files"* && $e1 == *"only if one fails"* && $e2 == *"Your tools: Read, Glob, Grep."* && $e2 == *"Your final message is the verdict"* && $e3 == *"Your tools: Read, Bash."* && $e3 != *"no shell"* && $e3 == *"Your final message is exactly one line"* ]] \
    && [ -z "$(echo '{"agent_type":"Explore"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-start.sh")" ] && jq -e '.hooks.SubagentStart[0].matcher == "developer|reviewer|tester"' "$P/.claude/settings.json" >/dev/null \
    && pass M12 "agent-start.sh tells a developer and a reviewer their environment, the tools read from their own agent file; other agents get nothing" || fail M12 "agent environment" "$e1 | $e2 | $e3"
  cp "$WF_ROOT/template/.claude/agents/developer.md" "$P/.claude/agents/developer.md"   # (M12 changed its tools)
  local roles; roles=$(jq -c '.agents.roles' "$P/.claude/wf.json")
  printf -- '---\nname: scout\ntools: Read, Grep\n---\nYou scout.\n' >"$P/.claude/agents/scout.md"
  "$WF_ROOT/wf/apply.sh" "$P" '.agents.roles.scout = "report"' --local >/dev/null 2>&1; local ra=$?
  e4=$(echo '{"agent_type":"scout"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-start.sh" | jq -r .hookSpecificOutput.additionalContext)
  e5=$(echo '{"agent_type":"tester"}' | CLAUDE_PROJECT_DIR=$P "$P/.claude/hooks/agent-start.sh" | jq -r .hookSpecificOutput.additionalContext)
  local mt; mt=$(jq -r '.hooks.SubagentStart[0].matcher' "$P/.claude/settings.json")
  "$WF_ROOT/wf/apply.sh" "$P" '.agents.roles.reviewer = "implement"' --local >/dev/null 2>&1; local rb=$?
  "$WF_ROOT/wf/apply.sh" "$P" '.agents.roles.tester = {stage: "implement", classes: ["C"]}' --local >/dev/null 2>&1; local rc3=$?
  "$WF_ROOT/wf/apply.sh" "$P" '.agents.roles.ghost = "review"' --local >/dev/null 2>&1; local rd=$?
  [ "$roles" = '{"developer":"implement","reviewer":"review","tester":{"stage":"implement","classes":["A"]}}' ] && [ $ra = 0 ] && [ $rb = 2 ] && [ $rc3 = 2 ] && [ $rd = 2 ] \
    && [[ $e4 == *"Nothing you do is committed"* && $e5 == *"commit message"* && $mt == "developer|reviewer|scout|tester" ]] \
    && pass M14 "roles are mapped to stages in wf.json: the environment text follows the stage, the matcher follows the roles; a reviewer that implements, a tester in class C and a role without a file are refused" || fail M14 "roles and stages" "roles=$roles ra=$ra rb=$rb rc3=$rc3 rd=$rd mt=$mt"
  local TC=$W/tc k ci; mkdir -p "$TC"; rm -rf "${TC:?}"/*
  for k in node go py make flag; do mkdir "$TC/$k" && git -C "$TC/$k" init -q -b main; done
  printf '{}\n' >"$TC/node/package.json"; : >"$TC/node/package-lock.json"; printf 'module x\n' >"$TC/go/go.mod"; printf 'pytest\n' >"$TC/py/requirements.txt"
  printf 'ci:\n\t@true\n' >"$TC/make/Makefile"; printf '{}\n' >"$TC/make/package.json"; printf '{}\n' >"$TC/flag/package.json"
  for k in node go py make; do "$WF_ROOT/wf/mount.sh" "$TC/$k" operator/$k >"$TC/$k.out" 2>&1; done; "$WF_ROOT/wf/mount.sh" "$TC/flag" operator/flag --ci "npm run all" >/dev/null 2>&1
  ci=$(for k in node go py make flag; do jq -c '.ci | [.image, .full, .fast]' "$TC/$k/.claude/wf.json"; done | tr '\n' ' ')
  [ "$ci" = '["docker.io/library/node:22","npm ci && npm test","npm test"] ["docker.io/library/golang:1.23","go vet ./... && go test ./...","go test ./..."] ["docker.io/library/python:3.12","pip install -q -r requirements.txt && pip install -q pytest && python -m pytest","python -m pytest"] ["localhost/wf-tools:dev","make ci","make ci-fast"] ["docker.io/library/node:22","npm run all","npm test"] ' ] \
    && grep -qx '      image: docker.io/library/node:22' "$TC/node/.forgejo/workflows/ci.yml" && grep -qx '      - run: npm ci && npm test' "$TC/node/.forgejo/workflows/ci.yml" && grep -q 'detected the node toolchain' "$TC/node.out" && ! grep -q detected "$TC/make.out" \
    && pass M15 "mount.sh recognises the toolchain from a marker file (node, go, python; image from wf.yml): the CI file and wf.json follow; make ci wins over a marker, a flag over the detection" || fail M15 "toolchain detection" "$ci"
  local G=$W/gen gf=docs/architecture.generated.dsl d1 d2 gk; rm -rf "$G"; mkdir -p "$G"; cp -a "$WF_ROOT/sample-app/." "$G/" && git -C "$G" init -q -b main && "$WF_ROOT/wf/mount.sh" "$G" operator/sample-app >/dev/null 2>&1
  mkdir -p "$G/src/web/sub" "$G/src/web/lib" "$G/scripts"; printf '/** Web entry. */\nimport { a } from "./sub/a";\nconst b = require("./lib");\n' >"$G/src/web/main.js"; printf '// The a part.\nexport const a = 1;\n' >"$G/src/web/sub/a.ts"
  printf 'export {};\n' >"$G/src/web/lib/index.js"; printf 'import "../main";\n' >"$G/src/web/main.test.js"; printf '// Package srv serves requests.\npackage srv\n' >"$G/src/srv.go"; printf '"""not code"""\n' >"$G/scripts/tool.py"
  printf 'x = 1\n' >"$G/src/wordtools/a_b.py"; mkdir -p "$G/src/wordtools/a" && printf 'x = 2\n' >"$G/src/wordtools/a/b.py"; printf 'from . import cli\nfrom wordtools.text import slugify\n' >"$G/src/wordtools/c.py"
  "$WF_ROOT/wf/mount.sh" "$G" operator/sample-app >/dev/null 2>&1   # the readers of the languages that came with the fixtures (javascript, typescript, go)
  (cd "$G" && python3 .claude/hooks/model.py) && d1=$(md5sum <"$G/$gf") && (cd "$G" && python3 .claude/hooks/model.py) && d2=$(md5sum <"$G/$gf") && gk=$(cat "$G/$gf")
  [ "$d1" = "$d2" ] && python3 "$WF_ROOT/wf/dsl-check.py" "$G/$gf" \
    && grep -q 'm_src_wordtools_cli_py -> m_src_wordtools_text_py "imports"' <<<"$gk" && grep -q 'm_src_wordtools___main___py -> m_src_wordtools_cli_py "imports"' <<<"$gk" && grep -q 'm_src_wordtools_c_py -> m_src_wordtools_cli_py' <<<"$gk" && grep -q 'm_src_wordtools_c_py -> m_src_wordtools_text_py' <<<"$gk" && ! grep -q 'm_src_wordtools_c_py -> m_src_wordtools___init___py' <<<"$gk" \
    && grep -q 'component "cli.py" "wordtools command line' <<<"$gk" && grep -q 'm_src_web_main_js -> m_src_web_sub_a_ts "imports"' <<<"$gk" && grep -q 'm_src_web_main_js -> m_src_web_lib_index_js "imports"' <<<"$gk" \
    && grep -q 'component "srv.go" "serves requests." "Go"' <<<"$gk" && ! grep -q 'srv.go.* -> \|-> .*srv_go' <<<"$gk" && ! grep -q 'main.test.js\|tool.py' <<<"$gk" && grep -q 'm_src_wordtools_a_b_py_1' <<<"$gk" && grep -q 'container "web"' <<<"$gk" && grep -q 'container "src"' <<<"$gk" \
    && pass M16 "model.py: one container per top-level folder of class B, one component per code file with its docstring or comment, imports of python and javascript/typescript as relationships; tests and files outside class B left out; same input, same bytes; colliding names get distinct identifiers" || fail M16 "model.py" "$(python3 "$WF_ROOT/wf/dsl-check.py" "$G/$gf" 2>&1 | head -3 | oneline) $d1/$d2"
  printf 'workspace "x" {\n model {\n  a = softwareSystem "A" "d"\n  a = softwareSystem "B" "d"\n  a -> ghost "uses"\n }\n' >"$G/bad.dsl"
  out=$(python3 "$WF_ROOT/wf/dsl-check.py" "$G/bad.dsl" 2>&1); rc=$?
  rm -rf "$W/mnt3"; mkdir -p "$W/mnt3" && git -C "$W/mnt3" init -q && "$WF_ROOT/wf/mount.sh" "$W/mnt3" operator/m3 --model "" >/dev/null 2>&1
  [ $rc = 1 ] && grep -q 'duplicate identifier a' <<<"$out" && grep -q 'ghost is not defined' <<<"$out" && grep -q 'unbalanced braces' <<<"$out" && [ "$(jq -r '.ci.model' "$G/.claude/wf.json")" = "python3 .claude/hooks/model.py" ] && [ "$(jq -r '.ci.model // "none"' "$W/mnt3/.claude/wf.json")" = none ] \
    && pass M17 "dsl-check.py reports a duplicate identifier, an undefined endpoint and unbalanced braces; mount.sh writes ci.model by default and --model '' leaves it out" || fail M17 "dsl-check and ci.model at mount" "rc=$rc $(oneline <<<"$out")"
  local CM=$W/cmono cw rv bad f rcb ok=1 co keep=$W/cm.keep
  rm -rf "${CM:?}"; mkdir -p "$CM/api/tests" "$CM/web" "$CM/docs" "$CM/tests" && git -C "$CM" init -q -b main
  printf 'flask\n' >"$CM/api/requirements.txt"; printf '{}\n' >"$CM/web/package.json"; : >"$CM/web/package-lock.json"; printf 'x\n' >"$CM/tests/requirements.txt"
  out=$("$WF_ROOT/wf/mount.sh" "$CM" operator/cmono 2>&1); cw=$CM/.forgejo/workflows/ci.yml
  rm -rf "${W:?}/cival"; mkdir -p "$W/cival" && cp "$cw" "$W/cival/ci.yml" && chmod -R a+rX "$W/cival"
  podman run --rm -v "$W/cival:/work:Z" -w /work "$RUNNER_IMAGE" forgejo-runner validate --directory . >/dev/null 2>&1; rv=$?
  mkdir -p "$W/cmono2/api" && git -C "$W/cmono2" init -q -b main && printf '{}\n' >"$W/cmono2/package.json" && printf 'x\n' >"$W/cmono2/api/requirements.txt" && "$WF_ROOT/wf/mount.sh" "$W/cmono2" operator/cmono2 >/dev/null 2>&1
  [ "$(jq -c '[.ci.components[].name]' "$CM/.claude/wf.json")" = '["api","web"]' ] && [ "$(jq -r '.ci.components[0].image' "$CM/.claude/wf.json")" = docker.io/library/python:3.12 ] && [ "$(jq -r '.ci.components[1].fast' "$CM/.claude/wf.json")" = "npm test" ] \
    && grep -qx '        working-directory: api' "$cw" && grep -qx '        working-directory: web' "$cw" && grep -qx '      image: docker.io/library/node:22' "$cw" && grep -qx '    needs: \[api, web\]' "$cw" && grep -qx '    if: ${{ always() }}' "$cw" \
    && grep -qF 'test "${{ needs.api.result }}" = success && test "${{ needs.web.result }}" = success' "$cw" && grep -q 'detected CI components' <<<"$out" && ! grep -q WARNING <<<"$out" && [ $rv = 0 ] && cfg check "$CM" >/dev/null 2>&1 \
    && ! jq -e '.ci.components' "$W/cmono2/.claude/wf.json" >/dev/null \
    && pass M18 "mount.sh with no toolchain at the root but one in folders below: one CI component per folder (own image, own check, own job), the aggregate job ci runs always and tests every component (a skipped required job would count as a pass); tests/ and docs/ are not components; a toolchain at the root wins; forgejo-runner validates the file" || fail M18 "CI components at mount" "rv=$rv $(jq -c '.ci.components // "none"' "$CM/.claude/wf.json" | cut -c1-120) $(oneline <<<"$out")"
  cp "$CM/.claude/wf.json" "$keep"
  for f in '.ci.components[0].name = "ci"' '.ci.components[1].name = "api"' '.ci.components[1].name = "Web UI"' '.ci.components[1].path = "../web"' '.ci.components[0].image = ""'; do
    "$WF_ROOT/wf/apply.sh" "$CM" "$f" --local >/dev/null 2>&1; rcb=$?; [ $rcb = 2 ] && cmp -s "$CM/.claude/wf.json" "$keep" || { ok=; bad+="$f rc=$rcb; "; }
  done
  "$WF_ROOT/wf/apply.sh" "$CM" '.ci.components[0].fast = "true"' --local >/dev/null 2>&1; co=$?
  [ -n "$ok" ] && [ $co = 0 ] && [ "$(jq -r '.ci.components[0].fast' "$CM/.claude/wf.json")" = true ] \
    && pass M19 "apply.sh refuses a component named ci (the required job), a duplicate or invalid name, a path outside the project and an empty image; a valid change is applied" || fail M19 "component rules" "${bad:-} co=$co"
  local PK=$W/pk0 PKE=$W/pk-empty PKM=$W/pk-mixed pm
  rm -rf "${PK:?}" "${PKE:?}" "${PKM:?}"; mkdir -p "$PKE" "$PK/src" "$PKM/src/ui" && git -C "$PK" init -q -b main && git -C "$PKM" init -q -b main
  printf '{}\n' >"$PK/package.json"; printf '"""m"""\n' >"$PK/src/m.py"; printf '{}\n' >"$PKM/package.json"; printf 'x\n' >"$PKM/pyproject.toml"; printf '"""m"""\n' >"$PKM/src/m.py"; printf '// ui\nexport {};\n' >"$PKM/src/ui/a.ts"
  out=$(WF_PACKS=$PKE "$WF_ROOT/wf/mount.sh" "$PK" operator/pk0 2>&1); pm=$("$WF_ROOT/wf/mount.sh" "$PKM" operator/pkm 2>&1)
  [ "$(jq -r .ci.full "$PK/.claude/wf.json")" = "make ci" ] && ! grep -q detected <<<"$out" && [ ! -d "$PK/.claude/hooks/readers" ] && [ ! -e "$PK/docs/architecture.generated.dsl" ] \
    && (cd "$PK" && python3 .claude/hooks/model.py) && [ ! -e "$PK/docs/architecture.generated.dsl" ] \
    && [ "$(ls "$PKM/.claude/hooks/readers" | tr '\n' ' ')" = "node.py python.py " ] && [ "$(jq -r .ci.image "$PKM/.claude/wf.json")" = docker.io/library/node:22 ] && grep -q 'component "a.ts" "ui"' "$PKM/docs/architecture.generated.dsl" && grep -q 'component "m.py" "m"' "$PKM/docs/architecture.generated.dsl" \
    && ! grep -rlEi 'package\.json|go\.mod|Cargo\.toml|pyproject|requirements\.txt|setup\.py|pytest|unittest|npm |golang|cargo' "$WF_ROOT"/wf/{mount,init,apply,repair,setup,lib}.sh "$WF_ROOT/wf/cfg.py" "$WF_ROOT/template/.claude" "$WF_ROOT/template/.forgejo" | grep -v __pycache__ | grep -q . \
    && [ "$(ls "$WF_ROOT"/packs/*/detect.py "$WF_ROOT"/packs/*/reader.py | wc -l)" = 8 ] \
    && pass M20 "language packs (packs/<name>/): the core names no language; with no pack mount.sh falls back to the defaults, writes no reader and the model writes nothing; with packs it copies the readers of the languages the project has files in (node before python when both markers are at the root) and the model reads them" || fail M20 "language packs" "$(oneline <<<"$out") | $(ls "$PKM/.claude/hooks/readers" 2>&1 | tr '\n' ' ') $(grep -rlEi 'package\.json|go\.mod|pyproject|pytest|unittest|npm ' "$WF_ROOT"/wf/{mount,init,apply,upgrade,setup,lib}.sh "$WF_ROOT/wf/cfg.py" "$WF_ROOT/template/.claude" 2>/dev/null | head -3 | oneline)"
  local BG=$W/bytecode; rm -rf "${BG:?}"; mkdir -p "$BG/src" && printf '"""m"""\n' >"$BG/src/m.py" && git -C "$BG" init -q -b main && "$WF_ROOT/wf/mount.sh" "$BG" operator/bg >/dev/null 2>&1   # no __pycache__ in its .gitignore
  git -C "$BG" add -A && git -C "$BG" -c user.name=t -c user.email=t@x commit -qm base
  env -u PYTHONDONTWRITEBYTECODE "$WF_ROOT/template/.claude/hooks/jail.sh" "$BG" sh -c 'python3 .claude/hooks/model.py' >/dev/null 2>&1
  [ -z "$(git -C "$BG" status --porcelain --untracked-files=all | grep -E '__pycache__|\.pyc')" ] && pass M21 "model.py leaves no bytecode in the worktree (the hook would take it for a write outside the agents' zone), whatever the environment" || fail M21 "bytecode from the model" "$(git -C "$BG" status --porcelain --untracked-files=all | head -3 | oneline)"
  local hs v; hs=$(jq -r '.forge.host' "$BG/.claude/wf.json"); cp "$BG/.claude/wf.json" "$BG/wf.json.keep"
  jq '.forge.host = "nowhere"' "$BG/wf.json.keep" >"$BG/.claude/wf.json"; out=$("$BG/.claude/hooks/forge" operator task-list 2>&1); rc=$?
  cp "$BG/wf.json.keep" "$BG/.claude/wf.json"; rm -f "$BG/wf.json.keep"; v=$("$BG/.claude/hooks/forge" operator nosuchverb 2>&1)
  [ "$hs" = forgejo ] && [ -f "$BG/.claude/hooks/host-forgejo.sh" ] && [ $rc = 2 ] && [[ $out == *"unknown forge host: nowhere"* ]] && [[ $v == *"no verb 'nosuchverb' for role operator"* ]] \
    && pass M22 "the forge tool does its verbs through the project's host file: mount writes forge.host and the file, an unknown host or verb is refused" || fail M22 "host file" "host=$hs rc=$rc $(oneline <<<"$out $v")"
  local CP=$W/ciprof miss= f chk
  rm -rf "$CP"; mkdir -p "$CP/src"; printf '"""m"""\n' >"$CP/src/m.py"; printf 'x\n' >"$CP/requirements.txt"; git -C "$CP" init -q -b main
  out=$(WF_PACKAGE=ci "$WF_ROOT/wf/mount.sh" "$CP" owner/cionly --host github 2>&1); rc=$?
  for f in .claude/wf.json .claude/hooks/forge .claude/hooks/lib.sh .claude/hooks/paths.py .claude/hooks/host-github.sh .github/workflows/ci.yml CODEOWNERS; do [ -e "$CP/$f" ] || miss+=" $f"; done
  for f in .claude/agents .claude/settings.json .claude/skills CLAUDE.md .claude/hooks/agent-done.sh .claude/hooks/jail.sh .claude/hooks/review-run.sh .claude/hooks/host-forgejo.sh .forgejo .gitignore docs/architecture.generated.dsl; do [ ! -e "$CP/$f" ] || miss+=" (unwanted) $f"; done
  jq -e '.profile == "ci" and (has("tasks") | not) and (has("agents") | not) and (has("policy") | not) and .forge.host == "github"' "$CP/.claude/wf.json" >/dev/null || miss+=" wf.json"
  python3 "$WF_ROOT/wf/cfg.py" check "$CP" >/dev/null 2>&1 || miss+=" cfg-check"
  chk=$("$WF_ROOT/wf/apply.sh" "$CP" '.risk.B.paths += ["lib/**"]' --local 2>&1); [ $? = 0 ] && [ ! -e "$CP/.claude/settings.json" ] && grep -q '^/.claude/\*\* @owner$' "$CP/CODEOWNERS" || miss+=" apply($(oneline <<<"$chk" | cut -c1-60))"
  chk=$("$WF_ROOT/wf/repair.sh" "$CP" --check 2>&1); [ $? = 0 ] || miss+=" repair($(oneline <<<"$chk" | cut -c1-60))"
  chk=$("$WF_ROOT/wf/task.sh" "$CP" new x --target src 2>&1); [ $? = 2 ] && grep -q 'ci profile' <<<"$chk" || miss+=" task.sh"
  [ $rc = 0 ] && [ -z "$miss" ] && pass M23 "mount.sh as the wf-ci package (WF_PACKAGE=ci): the CI, the risk classes and the forge tool alone (no agents, no settings, no tasks repository), the rules still change through apply.sh, repair.sh has nothing to do, the agents' scripts refuse it" "$(oneline <<<"$out" | cut -c1-50)" || fail M23 "profile ci" "rc=$rc missing:$miss"
  local before keep; miss=   # the same project, mounted again with the agents profile: what exists stays, what the agents need is added
  jq '.ci.fast = "make mine"' "$CP/.claude/wf.json" >"$CP/x.json" && mv "$CP/x.json" "$CP/.claude/wf.json"; echo '# mine' >>"$CP/.github/workflows/ci.yml"
  before=$(cd "$CP" && find . -path ./.git -prune -o -type f ! -name wf.json -print | sort | xargs sha256sum); keep=$(jq -S 'del(.profile)' "$CP/.claude/wf.json")
  out=$("$WF_ROOT/wf/mount.sh" "$CP" owner/cionly --host github 2>&1); rc=$?   # (the checkout is the full package; repair.sh below uses the same)
  [ -z "$(cd "$CP" && sha256sum -c --quiet <<<"$before" 2>&1)" ] || miss+=" a file changed or went"
  [ "$(jq -S 'del(.agents, .policy, .tasks, .ci.model, .profile)' "$CP/.claude/wf.json")" = "$(jq -S 'del(.ci.model)' <<<"$keep")" ] || miss+=" a value of wf.json changed"
  jq -e '(.profile // "agents") == "agents" and (.agents.roles | has("developer")) and has("policy") and .tasks == "owner/cionly-tasks" and .ci.fast == "make mine"' "$CP/.claude/wf.json" >/dev/null || miss+=" wf.json"
  [ -e "$CP/.claude/settings.json" ] && [ -e "$CP/.claude/agents/developer.md" ] && [ -e "$CP/.claude/hooks/agent-done.sh" ] || miss+=" agents files"
  python3 "$WF_ROOT/wf/cfg.py" check "$CP" >/dev/null 2>&1 || miss+=" cfg-check"
  chk=$("$WF_ROOT/wf/repair.sh" "$CP" --check 2>&1); [ $? = 0 ] || miss+=" repair($(oneline <<<"$chk" | cut -c1-60))"
  [ $rc = 0 ] && [ -z "$miss" ] && pass M26 "a project mounted with ci and mounted again with agents: every file and value that existed stays (the CI file and the project's own wf.json values included), the agents' files, settings and the agents' part of wf.json are added, cfg check and repair.sh agree" || fail M26 "ci to agents" "rc=$rc$miss $(oneline <<<"$out" | cut -c1-120)"
  miss=$(python3 - "$WF_ROOT" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1]); L = json.load(open(root / "wf/layers.json")); covered = []; entries = []
for k, v in L.items():
    if k != "packages":
        entries += ["template/" + f for f in v.get("template", []) + v.get("sources", [])] + v.get("tools", [])
files = [str(f.relative_to(root)) for d in ("template", "wf", "packs") for f in (root / d).rglob("*") if f.is_file() and "__pycache__" not in f.parts]
orphans = [f for f in sorted(files) if not any(f == c or f.startswith(c + "/") for c in entries)]
absent = [c for c in entries if not (root / c).exists()]
print(" ".join(["(in no layer) " + f for f in orphans] + ["(not there) " + c for c in absent]))
PY
)
  [ -z "$miss" ] && pass M24 "wf/layers.json: every file of template/, wf/ and packs/ belongs to a layer, and every file a layer names exists (the packages are built from it)" "$(jq -r '[keys[] | select(. != "packages")] | join(" ")' "$WF_ROOT/wf/layers.json")" || fail M24 "layers manifest" "$miss"
  local SP=$W/shellproj wt hk bad= o
  rm -rf "$SP"; mkdir -p "$SP/src" "$SP/docs"; printf 'x\n' >"$SP/docs/n.md"; git -C "$SP" init -q -b main
  "$WF_ROOT/wf/mount.sh" "$SP" owner/shellp --host github >/dev/null 2>&1
  [ "$(jq '.hooks.PreToolUse | length' "$SP/.claude/settings.json")" = 1 ] || bad+=" default-settings-have-a-bash-hook"   # no shell role: settings as before
  "$WF_ROOT/wf/apply.sh" "$SP" '.agents.roles.developer = {stage: "implement", shell: true}' --local >/dev/null 2>&1 && bad+=" marked-but-no-bash-accepted"
  "$WF_ROOT/wf/apply.sh" "$SP" '.agents.roles["developer-shell"] = "implement"' --local >/dev/null 2>&1 && bad+=" bash-but-unmarked-accepted"
  "$WF_ROOT/wf/apply.sh" "$SP" '.agents.roles["developer-shell"] = {stage: "implement", shell: true}' --local >/dev/null 2>&1 || bad+=" shell-role-refused"
  [ "$(jq '[.hooks.PreToolUse[] | select(.matcher == "Bash")] | length' "$SP/.claude/settings.json")" = 1 ] || bad+=" no-bash-hook-in-settings"
  git -C "$SP" add -A && git -C "$SP" -c user.name=t -c user.email=t@x commit -qm base && wt=$SP/.claude/worktrees/s1 && git -C "$SP" worktree add -q "$wt" -b s1
  hk=$SP/.claude/hooks/agent-bash.sh
  hin() { jq -nc --arg t "$1" --arg c "$2" --arg cmd "$3" '{agent_id: "a1", agent_type: $t, cwd: $c, tool_input: {command: $cmd, description: "d"}}'; }   # TYPE CWD COMMAND: what the hook gets from a subagent
  o=$(printf '{"tool_input":{"command":"id"}}' | CLAUDE_PROJECT_DIR=$SP "$hk"); [ -z "$o" ] || bad+=" main-session-spoken-to"
  [ "$(hin developer "$wt" id | CLAUDE_PROJECT_DIR=$SP "$hk" | jq -r .hookSpecificOutput.permissionDecision)" = deny ] || bad+=" role-without-shell-allowed"
  [ "$(hin developer-shell "$SP" id | CLAUDE_PROJECT_DIR=$SP "$hk" | jq -r .hookSpecificOutput.permissionDecision)" = deny ] || bad+=" outside-worktrees-allowed"
  o=$(hin developer-shell "$wt" "echo in >ok.txt; echo out >../../out.txt; echo h >'$HOME/wf-shell-probe'; curl -sS -m 3 -o /dev/null https://example.com; echo \$? >curl.rc; ls '$STATE' | wc -l >state.n" | CLAUDE_PROJECT_DIR=$SP "$hk")
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$o")" = allow ] && [ "$(jq -r .hookSpecificOutput.updatedInput.description <<<"$o")" = d ] || bad+=" shell-role-not-allowed"
  (cd /tmp && bash -c "$(jq -r .hookSpecificOutput.updatedInput.command <<<"$o")") >/dev/null 2>&1
  [ -e "$wt/ok.txt" ] && [ ! -e "$SP/.claude/out.txt" ] && [ ! -e "$HOME/wf-shell-probe" ] && [ "$(cat "$wt/curl.rc" 2>/dev/null)" != 0 ] && [ "$(cat "$wt/state.n" 2>/dev/null)" = 0 ] || bad+=" not-confined(in=$([ -e "$wt/ok.txt" ] && echo y || echo n) out=$([ -e "$SP/.claude/out.txt" ] && echo y || echo n) curl=$(cat "$wt/curl.rc" 2>/dev/null) state=$(cat "$wt/state.n" 2>/dev/null))"
  rm -f "$HOME/wf-shell-probe"
  [ -z "$bad" ] && pass M25 "a role marked shell: its Bash goes through agent-bash.sh and runs in the jail (the worktree writable, nothing outside it, no network, no state folder); the main session is not touched; a role without shell, or a directory that is no agent worktree, is denied; the config refuses a Bash tool that is not marked and a mark without the tool" "$(oneline <<<"$o" | cut -c1-40)" || fail M25 "shell role" "$bad"
}

# ---------------------------------------------------------------- project (a non-sample project put on the forge and changed; no model)
scenario_project() {
  local N=$W/proj9 app=wfcheck-proj tasks=wfcheck-proj-tasks c out rc
  for r in "$app" "$tasks"; do api_raw wf-admin DELETE "/repos/$OWNER/$r" >/dev/null; done
  mkdir -p "$N" && cp -a "$WF_ROOT/sample-app/." "$N/" && git -C "$N" init -q -b main && git -C "$N" add -A && git -C "$N" -c user.name=t -c user.email=t@x commit -qm "a project"
  "$WF_ROOT/wf/mount.sh" "$N" "$OWNER/$app" >/dev/null 2>&1 && git -C "$N" add -A && git -C "$N" -c user.name=t -c user.email=t@x commit -qm "chore: mount the workflow"
  out0=$(mkrepo "$app" 2>&1; mkrepo "$tasks" true 2>&1); rc0=$?; e1=$(api wf-admin GET "/repos/$OWNER/$app" | jq -r .empty); p1=$(api_raw wf-admin GET "/repos/$OWNER/$app/branch_protections/main")   # the empty repository: no main, no protection
  out1=$("$WF_ROOT/wf/setup.sh" "$N" 2>&1); rc1=$?   # no main yet: refused
  git_as wf-admin -C "$N" push -q "$BASE/$OWNER/$app.git" HEAD:refs/heads/main; out=$("$WF_ROOT/wf/setup.sh" "$N" 2>&1); rc=$?   # the user's push, then the rules
  c=$(api wf-admin GET "/repos/$OWNER/$app/branch_protections/main" | jq -r .protected_file_patterns)
  [ $rc0 = 0 ] && [ "$e1" = true ] && [ "$p1" != 200 ] && [ $rc1 = 2 ] && grep -q 'has no main' <<<"$out1" && [ $rc = 0 ] && [ "$(api wf-admin GET "/repos/$OWNER/$app/branches/main" | jq -r .commit.id)" = "$(git -C "$N" rev-parse HEAD)" ] && [ "$c" = "$(cfg protected "$N")" ] \
    && [ "$(api wf-admin GET "/repos/$OWNER/$app/collaborators/bot-dev/permission" | jq -r .permission)" = write ] \
    && api wf-admin GET "/repos/$OWNER/$tasks/labels" | jq -e 'any(.[]; .name == "risk:B")' >/dev/null \
    && pass P01 "the user creates the empty repository; setup.sh refuses it until the user has pushed main, then sets the rules (protection from the project's own class C, bots, a tasks repository) and pushes nothing" "$app, $tasks" \
    || fail P01 "setup a project" "rc0=$rc0 rc1=$rc1 e1=$e1 p1=$p1 rc=$rc $(oneline <<<"$out0 $out1 $out") protected=$c"
  out=$("$WF_ROOT/wf/apply.sh" "$N" '.risk.B.paths += ["lib/**"]' 2>&1); rc=$?
  [ $rc = 0 ] && api wf-admin GET "/repos/$OWNER/$app/contents/.claude/settings.json?ref=main" | jq -r .content | base64 -d | jq -e '.permissions.allow | index("Edit(/lib/**)")' >/dev/null \
    && [ "$(git -C "$N" rev-parse HEAD)" = "$(api wf-admin GET "/repos/$OWNER/$app/branches/main" | jq -r .commit.id)" ] && [ -z "$(git -C "$N" status --porcelain)" ] \
    && pass P02 "apply.sh lands a rule change on main (PR, CI, force-merge) and brings the checkout to the new main" "$(grep -o 'PR #[0-9]*' <<<"$out" | head -1)" \
    || fail P02 "apply lands a change" "rc=$rc $(oneline <<<"$out")"
  out=$("$WF_ROOT/wf/apply.sh" "$N" '.risk.C.paths += ["Dockerfile"]' 2>&1); rc=$?
  c=$(api wf-admin GET "/repos/$OWNER/$app/branch_protections/main" | jq -r .protected_file_patterns)
  [ $rc = 0 ] && [[ $c == *";Dockerfile" ]] && jq -e '.permissions.deny | index("Read(/Dockerfile)")' "$N/.claude/settings.json" >/dev/null \
    && pass P03 "a new class C path: the forge protects it and the agents are denied it" "$c" || fail P03 "new class C path" "rc=$rc $(oneline <<<"$out") protected=$c"
  out=$("$WF_ROOT/wf/task.sh" "$N" new "Add a thing" --target README.md --body "Do it." 2>/dev/null); rc=$?
  local nt; nt=$("$WF_ROOT/wf/task.sh" "$N" new "Code a thing" --target src --target tests/test_text.py 2>&1 >/dev/null | grep -c 'risk:B')
  "$WF_ROOT/wf/task.sh" "$N" new "No target" >/dev/null 2>&1; local r1=$?; "$WF_ROOT/wf/task.sh" "$N" new "Bad target" --target nothing/here >/dev/null 2>&1; local r2=$?
  [ $rc = 0 ] && [ "$out" = "$(printf 'Task #1: Add a thing. Target: README.md\n\nDo it.')" ] && [ "$("$WF_ROOT/wf/task.sh" "$N" prompt 1)" = "$out" ] \
    && [ "$(api wf-admin GET "$(R $tasks)/issues/1" | jq -r '[.labels[].name] | sort | join(",")')" = "risk:A,status:todo" ] && [ "$nt" = 1 ] \
    && [ $r1 = 2 ] && [ $r2 = 2 ] && [ "$(api wf-admin GET "$(R $tasks)/issues?state=open&type=issues" | jq length)" = 2 ] \
    && "$WF_ROOT/wf/task.sh" "$N" list | grep -q '^#1 .*Add a thing' \
    && pass P04 "task.sh needs a target: none or a missing one is refused, the risk follows from the targets, the prompt carries them" "${out%%$'\n'*}" || fail P04 "task.sh" "rc=$rc r1=$r1 r2=$r2 nt=$nt $out"
  local ap=$W/ap1 an
  git_as bot-dev clone -q "$BASE/$OWNER/$app.git" "$ap" && git -C "$ap" config user.name bot-dev && git -C "$ap" config user.email "bot-dev@$EMAIL_DOMAIN" && git -C "$ap" checkout -q -b x/ap1 \
    && printf '\n\ndef probe_ap1():\n    return "ap1"\n' >>"$ap/src/wordtools/text.py" \
    && printf '\n\nclass ProbeAp1Test(unittest.TestCase):\n    def test_probe(self):\n        from wordtools.text import probe_ap1\n        self.assertEqual(probe_ap1(), "ap1")\n' >>"$ap/tests/test_text.py" \
    && git -C "$ap" commit -qam "feat: probe ap1" && git_as bot-dev -C "$ap" push -q origin x/ap1 2>/dev/null
  an=$(api bot-dev POST "/repos/$OWNER/$app/pulls" '{"head":"x/ap1","base":"main","title":"feat: probe ap1","body":""}' | jq -r .number)
  local pre= i
  "$N/.claude/hooks/forge" dev review-request "$an" bot-review >/dev/null 2>&1   # the hold the hook makes for a task marked review:agent
  for i in $(seq 10); do   # the forge adds the CODEOWNERS request a moment after the PR opens
    pre=$(api wf-admin GET "/repos/$OWNER/$app/pulls/$an/reviews" | jq -r '[.[] | select(.state == "REQUEST_REVIEW") | .user.login] | join(",")'); [ -n "$pre" ] && break; sleep 2
  done
  out=$("$WF_ROOT/wf/waive.sh" "$N" "$an" 2>&1); rc=$?
  for i in $(seq 60); do [ "$(api wf-admin GET "/repos/$OWNER/$app/pulls/$an" | jq -r .merged)" = true ] && break; sleep 5; done   # CI runs, then the forge merges
  [ $rc = 0 ] && [ "$pre" = bot-review ] && [ "$(api wf-admin GET "/repos/$OWNER/$app/pulls/$an" | jq -r .merged)" = true ] \
    && api wf-admin GET "/repos/$OWNER/$app/pulls/$an/reviews" | jq -e 'all(.[]; .state != "APPROVED" and .state != "REQUEST_REVIEW")' >/dev/null \
    && pass P05 "waive.sh: the operator waives the review request of a class B PR, the forge merges it by the normal rules (CI green), no approval, no force-merge" "PR #$an" || fail P05 "waive.sh" "rc=$rc pre=$pre $(oneline <<<"$out")"
  local keep=$W/wf.p07 got want
  cp "$N/.claude/wf.json" "$keep"
  mk() { "$WF_ROOT/wf/task.sh" "$N" new probe --target src/wordtools "$@" 2>&1 | sed -n 's/^created task #\([0-9]*\).*/\1/p'; }   # a class B task
  lab() { api wf-admin GET "$(R $tasks)/issues/$1" | jq -r '[.labels[].name | select(startswith("review:"))] | sort | join(",")'; }
  setpol() { jq --arg f "$1" --arg r "$2" '.policy = {follow: $f, review: $r}' "$keep" >"$N/.claude/wf.json"; }
  setpol always exception; got="$(lab "$(mk)")|"
  setpol strict none; got+=$(lab "$(mk)")'|'$(lab "$(mk --no-review)")'|'
  setpol non-trivial none; got+=$(lab "$(mk)")'|'$(lab "$(mk --review)")'|'
  setpol never risk; got+=$(lab "$(mk --review --high-risk)")'|'
  setpol always both; got+=$(lab "$(mk --high-risk)")'|'$(lab "$("$WF_ROOT/wf/task.sh" "$N" new probe --target docs 2>&1 | sed -n 's/^created task #\([0-9]*\).*/\1/p')")'|'
  cp "$keep" "$N/.claude/wf.json"
  want=$(printf '%s|' review:agent review:agent "" "" review:agent review:operator review:agent,review:operator "")
  [ "$got" = "$want" ] && ! "$WF_ROOT/wf/apply.sh" "$N" '.policy.follow = "sometimes"' --local >/dev/null 2>&1 \
    && pass P07 "task.sh labels a class B task by the operator policy (follow: always | strict | non-trivial | never; review: risk | both), a class A task never; apply.sh refuses an unknown policy value" "${got//|/ | }" || fail P07 "policy labels" "got=$got want=$want"
  out=$("$WF_ROOT/wf/status.sh" "$N" 2>&1); rc=$?
  [ $rc = 0 ] && [[ $out == *"== stack"* && $out == *"== project $OWNER/$app"* && $out == *"roles: developer=implement"* && $out == *"-- tasks of $OWNER/$tasks (open)"* && $out == *"#1 [risk:A, status:todo] Add a thing"* && $out == *"-- pull requests (open)"* && $out == *"-- pipeline state"* ]] && ! grep -qE 'token|Authorization' <<<"$out" \
    && pass P06 "status.sh shows the stack, the project's roles, its open tasks and pull requests, the agents' worktrees and the pipeline's pending state, no secret" || fail P06 "status.sh" "rc=$rc $(oneline <<<"$out")"
  local I=$W/wfcheck-init ia=wfcheck-init h0 h1 n0 n1 st
  for r in "$ia" "$ia-tasks"; do api_raw wf-admin DELETE "/repos/$OWNER/$r" >/dev/null; done
  mkdir -p "$I" && cp -a "$WF_ROOT/sample-app/." "$I/" && git -C "$I" init -q -b main && git -C "$I" add -A && git -C "$I" -c user.name=t -c user.email=t@x commit -qm "a project" && printf 'wip\n' >"$I/notes.txt"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@x
  "$WF_ROOT/wf/install.sh" "$I" "$OWNER/$ia" --host forgejo >/dev/null 2>&1; local rn=$?   # no repository, no main: refused
  mkrepo "$ia" && mkrepo "$ia-tasks" true && git_as wf-admin -C "$I" push -q "$BASE/$OWNER/$ia.git" HEAD:refs/heads/main   # the forge as a user prepares it
  h0=$(git -C "$I" rev-parse HEAD); out=$("$WF_ROOT/wf/install.sh" "$I" "$OWNER/$ia" --host forgejo 2>&1); rc=$?; n0=$(git -C "$I" rev-list --count HEAD); st0=$(git -C "$I" status --porcelain | grep -c .)
  p2=$(api_raw wf-admin GET "/repos/$OWNER/$ia/branch_protections/main"); o1=$(git -C "$I" remote get-url origin)
  out2=$("$WF_ROOT/wf/install.sh" "$I" "$OWNER/$ia" --host forgejo 2>&1); rc2=$?; h1=$(git -C "$I" rev-parse HEAD); st=$(git -C "$I" status --porcelain | grep -c .)
  "$WF_ROOT/wf/install.sh" "$W/not-a-project" "$OWNER/x" --host forgejo >/dev/null 2>&1; local r3=$?
  [ "$rn" != 0 ] && [ $rc = 0 ] && [ "$n0" = 1 ] && [ "$st0" -ge 2 ] && [ "$p2" = 200 ] && [ "$o1" = "$BASE/$OWNER/$ia.git" ] && grep -q 'land.sh' <<<"$out" && [ $rc2 = 0 ] && [ "$h1" = "$h0" ] && [ "$st" = "$st0" ] \
    && [ "$(api wf-admin GET "/repos/$OWNER/$ia/branches/main" | jq -r .commit.id)" = "$h0" ] && api wf-admin GET "/repos/$OWNER/$ia-tasks/labels" | jq -e 'any(.[]; .name == "risk:B")' >/dev/null && [ $r3 = 2 ] \
    && pass P08 "install.sh is refused while the project has no main on the forge; with it, one run mounts the files and sets the rules, adds, commits and pushes nothing (main is the user's push), prints the land.sh command, and a rerun changes nothing; a folder that is not a git project is refused" "$ia" \
    || fail P08 "install.sh" "rn=$rn rc=$rc n0=$n0 st0=$st0 p2=$p2 rc2=$rc2 st=$st r3=$r3 $(oneline <<<"$out $out2")"
  local M=$W/wfcheck-addr; rm -rf "$M"; mkdir -p "$M" && git -C "$M" init -q -b main && git -C "$M" remote add origin http://forge.example:3000/acme/shop.git
  WF_FORGE_BASE= "$WF_ROOT/wf/mount.sh" "$M" acme/shop --host forgejo >/dev/null 2>&1; local ra=$?; local ba; ba=$(jq -r .forge.base "$M/.claude/wf.json")
  local M2=$W/wfcheck-addr2; rm -rf "$M2"; mkdir -p "$M2" && git -C "$M2" init -q -b main; WF_FORGE_BASE= "$WF_ROOT/wf/mount.sh" "$M2" acme/shop --host forgejo >/dev/null 2>&1; local rb=$?
  [ $ra = 0 ] && [ "$ba" = http://forge.example:3000 ] && [ $rb = 2 ] && [ ! -e "$M2/.claude" ] \
    && pass P09 "mount.sh takes the Forgejo's address from origin of the project (any host); with no origin it is refused and mounts nothing" "$ba" || fail P09 "forge address" "ra=$ra ba=$ba rb=$rb"
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  for r in "$app" "$tasks" "$ia" "$ia-tasks"; do api_raw wf-admin DELETE "/repos/$OWNER/$r" >/dev/null; done
}

# ---------------------------------------------------------------- github (the GitHub host, live; not part of `all`)
# A throwaway repository on github.com (its name starts with wf-spike, the file github/check-repo of the state folder holds owner/name; the tasks repository is
# owner/name-tasks), the credentials of wf/github-setup.sh, network and CI minutes. A project is mounted on it with --host github, landed, set up, then driven the
# way the pipeline works: the verbs, the hook with a stand-in for the agent, the reviewer's verdicts, the operator's tools. Its pull requests, branches and tasks
# are closed at the end. The channels of the state folder are off meanwhile (the hook's words would reach the user's own).
scenario_github() {
  local S=$STATE/github GR GT P=$W/ghproj F B f r k n h wt rc out bak=$STATE/.notify-bak-gh T00=$SECONDS
  ghapi() ( die() { say "$*"; exit 2; }; num() { :; }; APP=$GR TASKS=$GT U=operator; . "$WF_ROOT/template/.claude/hooks/host-github.sh"; api "$@" )   # USER METHOD PATH [JSON]
  gitgh() { GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=http.extraHeader GIT_CONFIG_VALUE_0="Authorization: basic $(printf 'x-access-token:%s' "$(cat "$S/operator.token")" | base64 -w0)" \
    GIT_CONFIG_KEY_1=credential.helper GIT_CONFIG_VALUE_1= GIT_TERMINAL_PROMPT=0 git "$@"; }
  [ -s "$S/check-repo" ] || { fail GH01 "the GitHub group has a throwaway repository" "no $S/check-repo (owner/wf-spike...)"; return; }
  GR=$(cat "$S/check-repo"); GT=$GR-tasks; B=$(( $(date +%s) % 100000 * 100 ))
  case ${GR#*/} in wf-spike*) ;; *) fail GH01 "the repository is a throwaway" "$GR does not start with wf-spike"; return;; esac
  for f in operator.token dev.app dev.pem review.app review.pem; do [ -s "$S/$f" ] || { fail GH01 "credentials in $S" "missing $f"; return; }; done
  r=$(for k in $(seq 20); do curl -4 -sS -o /dev/null --connect-timeout 3 -w '%{time_connect}\n' https://api.github.com/zen 2>/dev/null; done | awk '$1 > 0 {n++} END {print n + 0}')
  [ "$r" -ge 12 ] || { info GH00 "the connection to GitHub is too unreliable to judge anything now ($r of 20 connections made): the group did not run" ""; return; }   # (measured on one machine: about one connection in five failed, and in a bad hour most did; the host retries, but a check cannot tell a failed connection from a fault)
  r=$(for f in operator bot-dev bot-review; do for k in "$GR" "$GT"; do ghapi $f GET "/repos/$k" >/dev/null 2>&1 || echo "$f:$k"; done; done)
  [ -z "$r" ] && pass GH01 "the operator and both Apps reach the repository and its tasks repository" "$GR" || { fail GH01 "accounts reach the repositories" "no access: $r"; return; }
  ghclean() { # what runs leave on GitHub: open pull requests of the pipeline and of land.sh closed, their branches deleted, the probe tasks closed
    local n; for n in $(ghapi operator GET "/repos/$GR/pulls?state=open&per_page=100" | jq -r '.[] | select(.head.ref | test("^(agent/|worktree-|ops/)")) | .number'); do ghapi operator PATCH "/repos/$GR/pulls/$n" '{"state": "closed"}' >/dev/null 2>&1; done
    for n in $(ghapi operator GET "/repos/$GR/branches?per_page=100" | jq -r '.[].name | select(test("^(agent/|worktree-|ops/)"))'); do ghapi operator DELETE "/repos/$GR/git/refs/heads/$n" >/dev/null 2>&1; done
    for n in $(ghapi operator GET "/repos/$GT/issues?state=open&per_page=100" | jq -r '.[] | select(.title | test("^probe")) | .number'); do ghapi operator PATCH "/repos/$GT/issues/$n" '{"state": "closed"}' >/dev/null 2>&1; done; }
  ghclean
  for r in $(ghapi operator GET "/repos/$GR/rulesets" | jq -r '.[] | select(.name == "wf-main") | .id'); do ghapi operator DELETE "/repos/$GR/rulesets/$r" >/dev/null 2>&1; done   # as on a repository that has none: github-setup.sh sets it
  rm -rf "$bak"; mkdir -p "$bak"; mv "$STATE"/notify-url "$STATE"/notify-mail "$bak"/ 2>/dev/null
  rm -rf "$P"; gitgh clone -q "https://github.com/$GR.git" "$P" && git -C "$P" config user.name operator && git -C "$P" config user.email "operator@$EMAIL_DOMAIN"
  out=$("$WF_ROOT/wf/mount.sh" "$P" "$GR" "$GT" --host github --image docker.io/library/python:3.12 --ci 'test ! -e docs/red.flag' --fast true --model "" 2>&1); rc=$?
  # mount keeps the files a project has: the hooks that an earlier run landed on this repository are replaced by the template's, so that what is tested is the code of now
  "$WF_ROOT/wf/repair.sh" "$P" >/dev/null 2>&1
  F=$P/.claude/hooks/forge; export FORGE_WORK=$P; HOOK=$P/.claude/hooks/agent-done.sh
  # (the job image is a small one with git: the CI runs a dozen times in this group, and the image is pulled each time)
  jq '.ci.full = "test ! -e docs/red.flag" | .ci.fast = "true" | .ci.image = "docker.io/alpine/git:latest"' "$P/.claude/wf.json" >"$P/.wf.tmp" && mv "$P/.wf.tmp" "$P/.claude/wf.json"   # a wf.json that main already has keeps the CI of an earlier run
  rm -f "$P/CODEOWNERS.new" "$P/docs/red.flag"; python3 "$WF_ROOT/wf/cfg.py" codeowners "$P" >"$P/CODEOWNERS"; python3 "$WF_ROOT/wf/cfg.py" ci-file "$P" >"$P/.github/workflows/ci.yml"
  [ $rc = 0 ] && [ "$(jq -r '.forge.host + " " + .forge.base' "$P/.claude/wf.json")" = "github https://github.com" ] && grep -q "^/.claude/\*\* @${GR%%/*}$" "$P/CODEOWNERS" && [ -f "$P/.github/workflows/ci.yml" ] && [ ! -e "$P/.forgejo" ] \
    && pass GH02 "mount.sh --host github: forge.host and base, the CI file in .github/workflows, CODEOWNERS in GitHub's flavour with the repository's owner" "$(oneline <<<"$out" | cut -c1-60)" || fail GH02 "mount on GitHub" "rc=$rc $(oneline <<<"$out")"
  out=$("$WF_ROOT/wf/land.sh" -C "$P" "chore: mount the workflow" .claude CLAUDE.md .gitignore CODEOWNERS .github/workflows/ci.yml docs/red.flag 2>&1); rc=$?
  "$F" operator git -C "$P" fetch -q "$("$F" operator repo-url)" main >/dev/null 2>&1 && git -C "$P" checkout -q -f -B main FETCH_HEAD && (cd "$P" && "$F" dev fetch-main >/dev/null 2>&1)
  [ $rc = 0 ] && [ -z "$(git -C "$P" status --porcelain -- .claude CLAUDE.md CODEOWNERS .github .gitignore)" ] \
    && pass GH03 "land.sh lands class C on GitHub (PR from the operator, CI green, merge by the operator's bypass); landing the same files again changes nothing" "$(oneline <<<"$out" | cut -c1-70)" || fail GH03 "land.sh on GitHub" "rc=$rc $(oneline <<<"$out")"
  out=$("$WF_ROOT/wf/github-setup.sh" "$P" 2>&1); rc=$?
  r=$(ghapi operator GET "/repos/$GR/rulesets" | jq -r '.[] | select(.name == "wf-main") | .id'); r=$(ghapi operator GET "/repos/$GR/rulesets/$r" 2>/dev/null)
  k=$(ghapi operator GET "/repos/$GR"); n=$(ghapi operator GET "/repos/$GT/labels?per_page=100" | jq -r '[.[].name] | join(" ")')
  [ $rc = 0 ] && jq -e '[.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[] | "\(.context):\(.integration_id)"] | contains(["ci:15368"]) and (map(startswith("wf/review:")) | any)' <<<"$r" >/dev/null \
    && jq -e '[.rules[] | select(.type == "pull_request") | .parameters.require_code_owner_review] == [true] and (.bypass_actors | length) == 1' <<<"$r" >/dev/null \
    && jq -e '.allow_auto_merge and .allow_squash_merge and (.allow_merge_commit | not) and .delete_branch_on_merge' <<<"$k" >/dev/null \
    && [ -z "$(for l in risk:A risk:B risk:C review:agent review:operator status:todo status:in-review; do [[ " $n " == *" $l "* ]] || echo "$l"; done)" ] \
    && pass GH04 "github-setup.sh: squash only with auto-merge, the ruleset (code owner review; ci and wf/review required, each pinned to its App; the operator may bypass), the labels of the tasks repository; rerun is safe" "$(oneline <<<"$out" | cut -c1-70)" || fail GH04 "github-setup.sh" "rc=$rc $(oneline <<<"$out") labels=$n"

  # the operator's tools on the tasks repository, and the rules changed by apply.sh
  mk() { "$WF_ROOT/wf/task.sh" "$P" new "$1" --target "$2" "${@:3}" 2>&1; }   # TITLE TARGET [OPTION...]: the output of task.sh new
  out=$(mk "probe task" src); k=$(sed -n 's/^created task #\([0-9]*\).*/\1/p' <<<"$out")
  r=$("$F" dev task-labels "$k" 2>&1 | tr '\n' ' '); n=$("$F" dev task-status "$k" in-review 2>&1); f=
  [ -n "$k" ] || f+=" number"; [[ $r == *risk:B* && $r == *review:agent* && $r == *status:todo* ]] || f+=" labels"; [[ $n == *status:in-review* && $n != *status:todo* ]] || f+=" status"
  [[ $("$WF_ROOT/wf/task.sh" "$P" prompt "$k") == "Task #$k: probe task. Target: src"* ]] || f+=" prompt"; for _ in 1 2 3 4 5 6; do "$WF_ROOT/wf/task.sh" "$P" list | grep -q "^#$k " && break; sleep 5; done; "$WF_ROOT/wf/task.sh" "$P" list | grep -q "^#$k " || f+=" list($("$WF_ROOT/wf/task.sh" "$P" list 2>&1 | head -n 3 | tr '\n' ' ' | cut -c1-200))"   # (the list of issues lags a moment behind a change)
  [[ $("$F" dev task-show "$k") == "#$k open"* ]] || f+=" show"
  [ -z "$f" ] && pass GH05 "task.sh on GitHub issues: a class B task gets risk:B and review:agent by the policy; task-labels, task-status (one status label), task-show, prompt and list" "#$k $r" || fail GH05 "tasks on GitHub" "wrong:$f k=$k labels=$r status=$n"
  [ -n "$k" ] || { mv "$bak"/notify-* "$STATE"/ 2>/dev/null; rm -rf "$bak"; return; }   # no task: nothing below can run
  out=$("$WF_ROOT/wf/apply.sh" "$P" '.agents.roles.reviewer = {stage: "review", start: "operator"} | .policy.review = "both"' 2>&1); rc=$?
  [ $rc = 0 ] && [ "$(jq -r '.policy.review + " " + .agents.roles.reviewer.start' "$P/.claude/wf.json")" = "both operator" ] && [ "$(git -C "$P" status --porcelain | wc -l)" = 0 ] \
    && pass GH06 "apply.sh lands a rule change on GitHub and brings the checkout to the new main (the reviewer is the operator's to start, task.sh may now label a task review:operator)" "$(oneline <<<"$out" | cut -c1-70)" || fail GH06 "apply.sh on GitHub" "rc=$rc $(oneline <<<"$out")"

  # the pipeline hook, with a stand-in for the agent. The scenarios do not depend on each other, and what they wait for is GitHub's CI: their tasks and worktrees are
  # made first, one after the other, then each runs in the background (its rows spooled to a file, its hook's output in files of its own) and the CI runs overlap
  HOUT=$W/hout HERR=$W/herr; export WF_FORGE_LOG=$W/forge.log; : >"$WF_FORGE_LOG"
  ghwt() { (cd "$P" && "$F" dev fetch-main >/dev/null 2>&1); git -C "$P" worktree add -q "$P/.claude/worktrees/$1" -b "worktree-$1" origin/main >/dev/null 2>&1 && echo "$P/.claude/worktrees/$1"; }   # NAME
  ghtask() { local i t; for i in 1 2 3; do t=$(mk "$1" "$2" "${@:3}" | sed -n 's/^created task #\([0-9]*\).*/\1/p'); [ -z "$t" ] || break; sleep 5; done; echo "$t"; }   # TITLE TARGET [OPTION...]: the number of a new task
  ghpr() { grep -o 'PR #[0-9]*' "$HOUT" | head -n 1 | tr -dc 0-9; }
  ghmerged() { [ "$("$F" operator pr-json "$1" 2>/dev/null | jq -r .merged)" = true ]; }
  ghwait() { local t=$1; shift; while ! "$@"; do t=$((t - 5)); [ "$t" -gt 0 ] || return 1; sleep 5; done; }
  ghdrive() { # PR SECONDS: until it is merged; a PR that other merges left behind is brought up to date (the hook updates only while it runs, and the scenarios run side by side)
    local t=$2; while ! ghmerged "$1"; do
      [ "$("$F" dev pr-behind "$1" 2>/dev/null)" = current ] || { "$F" dev update-branch "$1" >/dev/null 2>&1; "$F" dev automerge "$1" >/dev/null 2>&1; }
      t=$((t - 10)); [ "$t" -gt 0 ] || return 1; sleep 10; done; }
  ghheld() { ! ghmerged "$1" && [ "$("$F" operator ci-state "$("$F" operator pr-json "$1" | jq -r .head_sha)")" = success ]; }   # PR: not merged although ci is green
  headof() { "$F" dev pr-show "$1" | sed -n '1s/.*head=\([0-9a-f]*\).*/\1/p'; }
  ghprep() { # TAG FILE CONTENT: a worktree on the branch agent/tN of its own with one commit, N from the run's number (nothing is pushed yet)
    local t=$((B + $1)) d=$P/.claude/worktrees/v$((B + $1)); (cd "$P" && "$F" dev fetch-main >/dev/null 2>&1)
    git -C "$P" worktree add -q "$d" -b "agent/t$t" origin/main >>"$W/ghb$1.log" 2>&1 || return 1
    mkdir -p "$d/$(dirname "$2")"; printf '%s\n' "$3" >"$d/$2"; git -C "$d" add -A && git -C "$d" -c user.name=bot-dev -c user.email="bot-dev@$EMAIL_DOMAIN" commit -qm "feat: v$t" >>"$W/ghb$1.log" 2>&1; }
  ghship() { # TAG: pushes the branch and opens its PR as bot-dev; prints "NUMBER HEAD"
    local t=$((B + $1)) d=$P/.claude/worktrees/v$((B + $1)) o r
    o=$(cd "$d" && "$F" dev push --force-with-lease 2>&1 && "$F" dev pr-open "feat: v$t" "$t" 2>&1) || { echo "$o" >>"$W/ghb$1.log"; return 1; }
    r=$(sed -n 's/^PR #\([0-9]*\) .*/\1/p' <<<"$o"); [ -n "$r" ] && echo "$r $(headof "$r")"; }
  ghworker() { local rows=$W/$1.rows; ( HOUT=$W/$1.o HERR=$W/$1.e; t0=$SECONDS; lap() { rec "T-$1" INFO "$2 at $((SECONDS - t0)) s" ""; }; rec() { printf '%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" >>"$rows"; printf '%-4s %-4s %s\n' "$1" "$2" "$3" >&2; }; "$1"; rec "T-$1" INFO "scenario $1 took $((SECONDS - t0)) s" "" ) & }   # FUNCTION

  gw7() { local rc= n=; hook developer "$T7" "$K7" "docs: probe g1"; rc=$?; n=$(ghpr); ghdrive "$n" 400; sleep 10
    [ $rc = 0 ] && [ -n "$n" ] && ghmerged "$n" && [ "$(ghapi operator GET "/repos/$GT/issues/$K7" | jq -r .state)" = closed ] && grep -qE 'no review needed|merged' "$HOUT" \
      && pass GH07 "the hook on GitHub, a class A task: push, PR (Closes the task), check wf/review success at once, auto-merge; GitHub merges when ci is green and closes the task in the other repository" "#$n task $K7" || fail GH07 "hook, no review" "rc=$rc n=$n $(hout)"; }
  gw8() { local rc= n=
    hook developer "$T8" "$K8" "feat: probe g2"; rc=$?; n=$(ghpr); lap gw8 "developer hook ended"
    [ $rc = 0 ] && grep -q 'it needs a review' "$HOUT" && [[ $("$F" review pr-show "$n") == *"reviews: bot-review:REQUEST_REVIEW"* ]] && ghheld "$n" && [ -f "$P/.claude/wf/review/t$K8.md" ] \
      && pass GH08 "a class B task (review:agent): the hook asks bot-review (the check wf/review in progress) and writes the packet; GitHub holds the merge although ci is green" "#$n" || fail GH08 "hook, review:agent" "rc=$rc n=$n $(hout) | forge: $(grep -E 'forge:|api ' "$WF_FORGE_LOG" | tail -n 3 | tr '\n' ' ' | cut -c1-300)"
    lap gw8 "first checks done"; hook reviewer "$P" "$K8" "verdict: approve" "rv-$K8"; rc=$?; lap gw8 "reviewer hook ended"   # (a PR that fell behind main meanwhile is updated first, so ci runs again)
    [ $rc = 0 ] && ghdrive "$n" 480 && pass GH09 "the reviewer's approval turns the check to success and GitHub merges" "#$n" || fail GH09 "approval merges" "rc=$rc $(hout)"; }
  gw10() { local rc= n= r= d1=
    hook developer "$T10" "$K10" "feat: probe g3"; n=$(ghpr); d1=$(hout); lap gw10 "developer hook ended"
    hook reviewer "$P" "$K10" $'verdict: request-changes\n- src/g3.txt: say what g3 is' "rv-$K10"; rc=$?; lap gw10 "request-changes ended"
    r=$("$F" review pr-show "$n" | grep '^reviews:')
    [ $rc = 0 ] && grep -q 'say what g3 is' "$HOUT" && [[ $r == *bot-review:REQUEST_CHANGES* ]] && ! ghmerged "$n" || fail GH10 "request-changes" "rc=$rc n=$n developer: $d1 | $r $(hout)"
    printf 'probe g3 %s, said\n' "$B" >"$T10/src/g3.txt"; hook developer "$T10" "$K10" "feat: probe g3 said"; rc=$?; lap gw10 "second developer hook ended"
    r=$("$F" review pr-show "$n" | grep '^reviews:'); hook reviewer "$P" "$K10" "verdict: approve" "rv2-$K10"; lap gw10 "approval ended"; ghdrive "$n" 480
    [ $rc = 0 ] && [[ $r == *bot-review:REQUEST_REVIEW* && $r != *REQUEST_CHANGES* ]] && ghmerged "$n" \
      && pass GH10 "request-changes holds the PR (the check fails) and the comments go back to the developer; its next push is asked for review again and the approval then merges" "#$n" || fail GH10 "request-changes round" "rc=$rc n=$n $r $(hout)"; }
  gw11() { local rc= n= out=
    # (other PRs merge meanwhile: a PR that fell behind is brought up to date first, and the pending request moves to its new head, where the operator reviews)
    hook developer "$T11" "$K11" "feat: probe g4"; rc=$?; n=$(ghpr); lap gw11 "developer hook ended"
    [ $rc = 0 ] && grep -q "also waits for the operator's review" "$HOUT" && hook reviewer "$P" "$K11" "verdict: approve" "rv-$K11" && grep -q "still waits for the operator's review" "$HOUT" && ! ghmerged "$n" \
      && { [ "$("$F" dev pr-behind "$n")" = current ] || { "$F" dev update-branch "$n" >/dev/null 2>&1; "$F" dev automerge "$n" >/dev/null 2>&1; }; } \
      && out=$("$WF_ROOT/wf/approve.sh" "$P" "$n" 2>&1) && ghdrive "$n" 400 \
      && pass GH11 "both labels: after the reviewer's approval the PR still waits for the operator; approve.sh (a real approval of the operator) completes the check and GitHub merges" "#$n $(oneline <<<"$out" | cut -c1-50)" || fail GH11 "both reviews" "rc=$rc n=$n $(hout) $out"; }
  gw12() { local rc= n= late=
    hook developer "$T12" "$K12" "docs: probe red"; rc=$?; n=$(ghpr); for _ in 1 2 3; do [ -n "$n" ] || n=$("$F" review pr-of "agent/t$K12" 2>/dev/null); done
    if [ $rc = 0 ] && grep -q 'CI still running' "$HOUT"; then   # CI took longer than the hook waits: it ends the same way, a moment later
      "$F" dev ci-wait "$n" 400 >/dev/null 2>&1; [[ $("$F" dev ci-wait "$n" 1) == "ci: failure"* ]] && "$F" dev ci-log "$n" >"$HERR" 2>&1 && printf 'CI is red on PR\n' >>"$HERR" && rc=2 late=" (CI finished after the hook's window; ci-log read from the tool)"; fi
    [ $rc = 2 ] && grep -q 'CI is red on PR' "$HERR" && grep -q 'red.flag' "$HERR" && [ -n "$n" ] && ! ghmerged "$n" \
      && pass GH12 "a red CI: the developer is sent back with the log of the failing job, and the PR is not merged" "#$n$late" || fail GH12 "red CI" "rc=$rc n=$n $(cat "$HOUT" "$HERR" | tr '\n' ' ' | cut -c1-500)"
    [ -z "$n" ] || ghapi operator PATCH "/repos/$GR/pulls/$n" '{"state": "closed"}' >/dev/null 2>&1; }
  gw13() { local n= k= h= rc=   # a held PR (review asked) and a PR without review: the second merges, the first falls behind main
    read -r n h <<<"$(ghship 1)"; [ -n "$n" ] || { fail GH13 "a first branch" "$(oneline <"$W/ghb1.log")"; return; }
    for _ in 1 2 3; do "$F" dev review-request "$n" bot-review >/dev/null 2>&1 && "$F" dev automerge "$n" >/dev/null 2>&1 && break; sleep 5; done   # (the hook tells the operator when it cannot: here the setup of the scenario is repeated)
    read -r k _ <<<"$(ghship 2)"; [ -n "$k" ] || { fail GH13 "a second branch" "$(oneline <"$W/ghb2.log")"; return; }
    "$F" dev automerge "$k" >/dev/null 2>&1; ghdrive "$k" 400
    [ "$("$F" dev pr-behind "$n")" = behind ] && [ "$("$F" dev update-branch "$n")" = updated ] && [ "$(headof "$n")" != "$h" ] && "$F" dev automerge "$n" >/dev/null 2>&1 \
      && [[ $("$F" review pr-show "$n") == *"reviews: bot-review:REQUEST_REVIEW"* ]] && ! ghmerged "$n" \
      && pass GH13 "a held PR that fell behind main: pr-behind says behind, update-branch moves the head, the new head's check carries the pending review over; it does not merge" "#$n" || fail GH13 "behind and update" "n=$n $("$F" review pr-show "$n" 2>&1 | tr '\n' ' ')"
    h=$(headof "$n"); printf 'x' | "$F" review approve "$n" "$(printf '0%.0s' $(seq 40))" - >/dev/null 2>&1; rc=$?
    printf 'fine\n' | "$F" review approve "$n" "$h" - >/dev/null 2>&1; ghdrive "$n" 480
    [ $rc != 0 ] && ghmerged "$n" && pass GH14 "an approval at another head is refused; at the head it merges the PR once ci has run again on the updated branch" "#$n" || fail GH14 "approval at the head" "rc=$rc n=$n"; }

  # the preparation, one after the other: tasks, worktrees and their files
  local T7 T8 T10 T11 T12 K7 K8 K10 K11 K12
  K7=$(ghtask "probe docs" docs); K8=$(ghtask "probe src" src); K10=$(ghtask "probe changes" src); K11=$(ghtask "probe both" src --high-risk); K12=$(ghtask "probe red" docs)
  T7=$(ghwt g1); T8=$(ghwt g2); T10=$(ghwt g3); T11=$(ghwt g4); T12=$(ghwt g5)
  printf '\nprobe g1\n' >>"$T7/docs/n.md"; printf 'probe g2 %s\n' "$B" >"$T8/src/g2.txt"; printf 'probe g3 %s\n' "$B" >"$T10/src/g3.txt"; printf 'probe g4 %s\n' "$B" >"$T11/src/g4.txt"; printf 'red\n' >"$T12/docs/red.flag"
  : >"$W/ghb1.log"; : >"$W/ghb2.log"; ghprep 1 src/v1.txt "v1 $B"; ghprep 2 src/v2.txt "v2 $B"
  [ -n "$K7$K8$K10$K11$K12" ] && [ -d "$T12" ] || { fail GH07 "tasks and worktrees for the hook scenarios" "tasks '$K7 $K8 $K10 $K11 $K12'"; ghclean; mv "$bak"/notify-* "$STATE"/ 2>/dev/null; rm -rf "$bak"; return; }
  info GHT0 "the setup and the preparation took $((SECONDS - T00)) s" ""; T00=$SECONDS
  rm -f "$W"/gw*.rows; for f in gw10 gw11 gw8 gw13 gw7 gw12; do   # the longest first, GH_PARALLEL (default 2) at a time: more at once made this network drop connections and the runs longer, not shorter
    while [ "$(jobs -rp | wc -l)" -ge "${GH_PARALLEL:-2}" ]; do sleep 3; done; ghworker $f; done; wait
  while IFS='|' read -r id r k out; do ROWS+=("$id|$r|$k|$out"); [ "$r" != FAIL ] || FAILS=$((FAILS + 1)); done < <(cat "$W"/gw*.rows 2>/dev/null | sort -V); info GHT9 "the scenarios side by side took $((SECONDS - T00)) s" ""
  cp "$WF_FORGE_LOG" "$WF_ROOT/.wf/github-forge.log" 2>/dev/null   # kept for diagnosis
  info GHT8 "calls that failed for good on the connection: $(grep -c ' -> 000' "$WF_FORGE_LOG"); GitHub rate limit answers: $(grep -c 'rate limit' "$WF_FORGE_LOG"); the check not readable in a minute: $(grep -c 'not readable yet' "$WF_FORGE_LOG"); slowest tool calls: $(grep -E '^forge [a-z]+ [a-z-]+: [0-9]+ s' "$WF_FORGE_LOG" | sort -t: -k2 -n -r | head -n 4 | sed 's/, exit.*//' | tr '\n' ';' | cut -c1-250)" ""   # the rows were printed as they came; here they are entered in order

  # what needs no CI: a class C file is refused, and the operator's verbs
  wt=$(ghwt g6); mkdir -p "$wt/.claude"; printf 'c\n' >"$wt/.claude/note.txt"; git -C "$wt" add -A -f; git -C "$wt" -c user.name=bot-dev -c user.email=x@y commit -qm "c"
  out=$(cd "$wt" && "$F" dev push --force-with-lease 2>&1); rc=$?
  [ $rc != 0 ] && grep -q 'class C' <<<"$out" && pass GH15 "forge dev push refuses a branch that changes a class C file, on GitHub too" "$(oneline <<<"$out" | cut -c1-60)" || fail GH15 "class C refused" "rc=$rc $(oneline <<<"$out")"
  r=$("$F" operator pr-list merged | jq 'length'); n=$("$F" operator pr-list open | jq -c 'type'); out=$("$WF_ROOT/wf/status.sh" "$P" 2>&1)
  [ "$r" = 3 ] && [ "$n" = '"array"' ] && grep -q 'forge github.com' <<<"$out" && grep -q '== project' <<<"$out" && ! grep -qE 'ghs_|github_pat_' <<<"$out" \
    && pass GH16 "the operator's verbs answer in the common JSON shape; status.sh shows a GitHub project, no secret" "merged $r" || fail GH16 "operator verbs, status.sh" "merged=$r open=$n $(oneline <<<"$out")"

  ghclean   # what the run left on GitHub, and the user's channels back
  mv "$bak"/notify-* "$STATE"/ 2>/dev/null; rm -rf "$bak"
}

# ---------------------------------------------------------------- package (the three packages built from wf/layers.json, installed on a project; offline)
scenario_package() {
  local D=$W/pkg v=check bad= p r t name proj o rc sums1 sums2 f
  rm -rf "$D"; mkdir -p "$D/dist" "$D/dist2" "$D/x"; "$WF_ROOT/wf/package.sh" --out "$D/dist3" ci >/dev/null 2>&1   # no --version: the number of the file VERSION
  o=$("$WF_ROOT/wf/package.sh" --version $v --out "$D/dist" 2>&1); rc=$?
  "$WF_ROOT/wf/package.sh" --version $v --out "$D/dist2" >/dev/null 2>&1
  sums1=$(cat "$D/dist/SHA256SUMS" 2>/dev/null); sums2=$(cat "$D/dist2/SHA256SUMS" 2>/dev/null)
  [ $rc = 0 ] && [ "$(ls "$D/dist"/wf-*.tar.gz | wc -l)" = 3 ] && (cd "$D/dist" && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1) && [ -n "$sums1" ] && [ "$sums1" = "$sums2" ] && [ -e "$(ls "$D"/dist3/wf-ci-"$(tr -d '[:space:]' <"$WF_ROOT/VERSION")"*.tar.gz 2>/dev/null | head -1)" ] \
    && pass PK1 "package.sh builds the three packages (ci, agents, full) from wf/layers.json with a SHA256SUMS that verifies; the same commit gives the same bytes; without --version the archives carry the number of the file VERSION" "$(oneline <<<"$o" | cut -c1-60)" || fail PK1 "package.sh" "rc=$rc $(oneline <<<"$o")"
  for p in ci agents full; do mkdir -p "$D/x/$p"; tar -xzf "$D/dist/wf-$p-$v.tar.gz" -C "$D/x/$p" --strip-components=1; done
  has() { [ -e "$D/x/$1/$2" ]; }   # PACKAGE PATH
  for f in wf/mount.sh wf/install.sh wf/cfg.py wf/layers.json template/.claude/hooks/forge template/.claude/hooks/host-github.sh template/.claude/hooks/host-forgejo.sh template/.github/workflows/ci.yml packs/python/detect.py install.sh PACKAGE README.md docs/usage.md wf/forgejo-rules.sh wf/setup.sh wf/github-setup.sh; do for p in ci agents full; do has $p $f || bad+=" $p:missing:$f"; done; done
  for f in template/.claude/agents/developer.md template/.claude/hooks/agent-done.sh template/.claude/hooks/jail.sh template/.claude/hooks/agent-bash.sh wf/task.sh wf/approve.sh; do has ci $f && bad+=" ci:has:$f"; for p in agents full; do has $p $f || bad+=" $p:missing:$f"; done; done
  for f in wf/env-check.sh wf/phase2-check.sh wf/package.sh wf/release.sh wf/bench.sh wf/forgejo.sh wf/bootstrap.sh wf/receiver.py wf/lab.yml Containerfile.wf-tools sample-app/Makefile tasks-repo/README.md docs/data/benchmarks.xml; do for p in ci agents full; do has $p $f && bad+=" $p:has:$f"; done; done   # the lab and the development files are in no package
  [ "$(cd "$D/x/full" && find . -type f | sort | grep -v '/pt-developer\.' )" = "$(cd "$D/x/agents" && find . -type f | sort)" ] || bad+=" full-differs-from-agents-by-more-than-ponytail"
  for f in docs/benchmark.md dev/RULES.md dev/GLOSSARY.md dev/findings.md docs/data/bench-last.txt; do for p in ci agents full; do has $p $f && bad+=" $p:has:$f"; done; done   # the documentation of a package is README.md and docs/usage.md; the rest of docs/ and dev/ stay in the repository
  for p in ci agents full; do [ "$(sed -n 's/^package=//p' "$D/x/$p/PACKAGE")" = $p ] && ! grep -q '^profiles=' "$D/x/$p/PACKAGE" || bad+=" PACKAGE-$p"; done
  for p in ci agents; do has $p template/.claude/agents/pt-developer.md && bad+=" $p:has:pt-developer"; done; has full template/.claude/agents/pt-developer.md && has full template/.claude/agents/pt-developer.LICENSE || bad+=" full:missing:pt-developer"
  [ -z "$bad" ] && pass PK2 "the contents nest: ci holds the core and both hosts and no agent file; agents adds the agent files, the hook, the jail and the agents' scripts, not the ponytail role; full differs from agents by the ponytail role alone; no package holds the checks, the benchmark, the sample, the local Forgejo stack, package.sh or release.sh; the documentation of all three is README.md and docs/usage.md and no other file of docs/ or dev/" "ci $(cd "$D/x/ci" && find . -type f | wc -l), agents $(cd "$D/x/agents" && find . -type f | wc -l), full $(cd "$D/x/full" && find . -type f | wc -l) files" || fail PK2 "package contents" "$bad"
  bad=
  for p in ci agents full; do   # each package installed on a project, and used from its own folder (the repository is not on its path)
    proj=$D/proj-$p; rm -rf "$proj"; mkdir -p "$proj/src"; printf '"""m"""\n' >"$proj/src/m.py"; printf 'x\n' >"$proj/requirements.txt"; git -C "$proj" init -q -b main
    t=agents; [ $p = ci ] && t=ci
    o=$(WF_STATE=$D/nostate "$D/x/$p/install.sh" "$proj" owner/pk-$p --host github 2>&1); rc=$?   # no credentials: the files are mounted, then the forge side says what is missing
    [ $rc = 2 ] && grep -q 'missing .*operator.token' <<<"$o" && [ "$(jq -r '.profile // "agents"' "$proj/.claude/wf.json")" = $t ] && [ -z "$(git -C "$proj" log --oneline 2>/dev/null)" ] && [ -z "$(git -C "$proj" diff --cached --name-only)" ] || bad+=" $p:install(rc=$rc $(oneline <<<"$o" | cut -c1-80))"
    [ "$t" = agents ] && { [ -e "$proj/.claude/agents/developer.md" ] && [ -e "$proj/.claude/settings.json" ] || bad+=" $p:agent-files"; } || { [ ! -e "$proj/.claude/agents" ] && [ ! -e "$proj/CLAUDE.md" ] || bad+=" $p:unwanted-agent-files"; }
    [ "$p" = full ] && { [ -e "$proj/.claude/agents/pt-developer.md" ] || bad+=" full:no-ponytail"; } || { [ ! -e "$proj/.claude/agents/pt-developer.md" ] || bad+=" $p:unwanted-ponytail"; }
    python3 "$D/x/$p/wf/cfg.py" check "$proj" >/dev/null 2>&1 || bad+=" $p:cfg-check"
    o=$("$D/x/$p/wf/apply.sh" "$proj" '.risk.B.paths += ["lib/**"]' --local 2>&1) || bad+=" $p:apply($(oneline <<<"$o" | cut -c1-60))"
    "$D/x/$p/wf/repair.sh" "$proj" --check >/dev/null 2>&1 || bad+=" $p:repair-not-clean"
    printf '# broken\n' >>"$proj/.claude/hooks/lib.sh"
    "$D/x/$p/wf/repair.sh" "$proj" --check >/dev/null 2>&1 && bad+=" $p:repair-misses-a-broken-file"
    o=$("$D/x/$p/wf/repair.sh" "$proj" 2>&1) && cmp -s "$proj/.claude/hooks/lib.sh" "$D/x/$p/template/.claude/hooks/lib.sh" || bad+=" $p:repair($(oneline <<<"$o" | cut -c1-60))"
    o=$("$D/x/$p/wf/status.sh" "$proj" 2>&1); grep -qi 'no such file\|command not found' <<<"$o" && bad+=" $p:status($(grep -i 'no such file\|command not found' <<<"$o" | head -1 | cut -c1-80))"
    mkdir -p "$D/refuse-$p"; git -C "$D/refuse-$p" init -q; o=$("$D/x/$p/install.sh" "$D/refuse-$p" owner/x --host github --profile ci 2>&1); rc=$?
    [ $rc = 2 ] && grep -q 'unknown option --profile' <<<"$o" && [ ! -e "$D/refuse-$p/.claude" ] || bad+=" $p:profile-flag-known(rc=$rc)"
  done
  mkdir -p "$D/proj-t"; git -C "$D/proj-t" init -q; o=$("$D/x/ci/install.sh" "$D/proj-t" owner/x owner/x-tasks --host github 2>&1); rc=$?; [ $rc = 2 ] && grep -q 'unknown option owner/x-tasks' <<<"$o" && [ ! -e "$D/proj-t/.claude" ] || bad+=" ci-knows-a-tasks-repository(rc=$rc)"
  o=$("$D/x/ci/install.sh" "$D/proj-t" owner/x --host github --model true 2>&1); rc=$?; [ $rc = 2 ] && grep -q 'unknown option --model' <<<"$o" && [ ! -e "$D/proj-t/.claude" ] || bad+=" ci-knows-model(rc=$rc)"
  mkdir -p "$D/proj-h"; git -C "$D/proj-h" init -q; o=$("$D/x/agents/install.sh" "$D/proj-h" owner/x 2>&1); rc=$?; [ $rc = 2 ] && grep -q -- '--host' <<<"$o" || bad+=" host-required(rc=$rc)"
  mkdir -p "$D/proj-c"; git -C "$D/proj-c" init -q; export WF_STATE=$D/nostate; "$D/x/ci/install.sh" "$D/proj-c" owner/x --host github >/dev/null 2>&1; [ -e "$D/proj-c/.claude/wf.json" ] && [ ! -e "$D/proj-c/.claude/agents" ] && { "$D/x/agents/install.sh" "$D/proj-c" owner/x --host github >/dev/null 2>&1; unset WF_STATE; :; } \
    && [ -e "$D/proj-c/.claude/agents/developer.md" ] && [ "$(jq -r '.profile // "agents"' "$D/proj-c/.claude/wf.json")" = agents ] || bad+=" ci-then-agents"
  [ -z "$bad" ] && pass PK3 "each package installs on a project from its own folder and decides what is installed (ci, agents, agents with the ponytail role) with no --profile option (an option a package does not take is not known to it, and nothing is installed); the config checks, apply.sh, repair.sh and status.sh run without a file of another package; repair.sh finds and replaces a broken file in the checkout; wf-ci knows no tasks repository and no --model, a missing --host is refused, wf-agents installed over a wf-ci project adds the agents" "$(ls "$D/x" | tr '\n' ' ')" || fail PK3 "install from the packages" "$bad"
}

case $GROUP in
  jail) scenario_jail;;
  hook) setup_scratch && { scenario_hook; scenario_hook_requests; scenario_notify; scenario_autoreview; scenario_model; };;
  autoreview) setup_scratch && scenario_autoreview;;
  model) setup_scratch && scenario_model;;
  components) scenario_components;;
  hookpar) setup_scratch && scenario_hookpar;;
  mount) scenario_mount;;
  project) scenario_project;;
  github) scenario_github;;
  package) scenario_package;;
  all) setup_scratch && { scenario_jail; scenario_hook; scenario_hook_requests; scenario_notify; scenario_autoreview; scenario_model; scenario_hookpar; }; scenario_mount; scenario_project; scenario_components; scenario_package;;
  *) echo "usage: phase2-check.sh hook|autoreview|model|components|hookpar|jail|mount|project|package|github|all" >&2; exit 2;;
esac
[ "${KEEP:-0}" = 1 ] || cleanup_scratch
print_table
[ "$FAILS" -eq 0 ]
