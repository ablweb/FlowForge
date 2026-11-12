#!/bin/bash
# Verifies the environment end to end and prints a pass/fail table; exits non-zero when a check fails.
# usage: env-check.sh [quick]     quick = static checks only (16 rows, about 8 s); default also runs the PR scenarios
# Scenarios run on scratch copies (envcheck-app, envcheck-tasks, envcheck-gh) built from the same wf.yml
# profiles, so sample-app and sample-tasks are never modified. KEEP=1 keeps the scratch repos.
# Rows: PASS/FAIL are checks. INFO rows (P*, G*) are probes whose answer goes to docs/findings.md.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/bootstrap.sh"
set +e

MODE=${1:-full}
export WF_MOUNT_FILTER='.risk.B.approver = "bot-review"'   # the scratch project holds class B for bot-review by CODEOWNERS (rows S10 to S13, the hook rows); the default has no standing approver
APP=envcheck-app TASKS=envcheck-tasks GH=envcheck-gh OWNER=operator
W=$(mktemp -d)
RCV_LOG=$STATE/receiver/receiver.jsonl
MAILPIT=http://localhost:$(cfg get forgejo.mailpit_ui_port)
RUNNER_IMAGE=$(cfg get forgejo.runner_image)
JOB_IMAGE=$(cfg get forgejo.job_image)
START=$(date +%s)
ROWS=() FAILS=0
trap 'rm -rf "$W"; rm -f "$BODY"' EXIT

rec() { ROWS+=("$1|$2|$3|$4"); [ "$2" != FAIL ] || FAILS=$((FAILS + 1)); printf '%-4s %-4s %s\n' "$1" "$2" "$3" >&2; }
pass() { rec "$1" PASS "$2" "${3:-}"; }
fail() { rec "$1" FAIL "$2" "${3:-}"; }
info() { rec "$1" INFO "$2" "${3:-}"; }
expect() { # ID NAME ACTUAL WANT
  if [ "$3" = "$4" ]; then pass "$1" "$2" "$3"; else fail "$1" "$2" "got '$3', want '$4'"; fi
}
oneline() { tr '\n' ' ' | sed 's/  */ /g' | cut -c1-110; }

R() { printf '/repos/%s/%s' "$OWNER" "$1"; }
code_of() { api_raw "$@"; }
reason() { jq -r '.message // empty' "$BODY" 2>/dev/null | sed 's/.*reason: //;s/\]\?$//' | oneline; }

wait_ci() { # REPO SHA [timeout]: success|failure|error|timeout
  local t=${3:-180} s
  while [ "$t" -gt 0 ]; do
    s=$(api wf-admin GET "$(R "$1")/commits/$2/status" 2>/dev/null | jq -r 'if (.statuses | length) == 0 then "none" else .state end')
    case $s in success|failure|error) echo "$s"; return;; esac
    sleep 3; t=$((t - 3))
  done
  echo timeout
}
pr_field() { api wf-admin GET "$(R "$APP")/pulls/$1" | jq -r "$2"; }
branch_exists() { [ "$(code_of wf-admin GET "$(R "$APP")/branches/$(printf %s "$1" | sed 's|/|%2F|g')")" = 200 ]; }
merge_as() { # USER N [extra JSON]: "HTTP-code reason"
  local c; c=$(code_of "$1" POST "$(R "$APP")/pulls/$2/merge" "$(jq -nc --argjson x "${3:-{\}}" '{Do: "squash", delete_branch_after_merge: true} + $x')")
  echo "$c $(reason)"
}
review_as() { code_of "$1" POST "$(R "$APP")/pulls/$2/reviews" "$(jq -nc --arg e "$3" '{event: $e, body: "env-check"}')"; }
reviews() { api wf-admin GET "$(R "$APP")/pulls/$1/reviews" | jq -r '[.[] | "\(.user.login):\(.state)"] | join(" ")'; }

devgit() { git_as bot-dev -C "$W/app" "$@"; }
branch() { devgit fetch -q origin && git -C "$W/app" checkout -q -B "$1" origin/main; }
push_branch() { # BRANCH MESSAGE
  git -C "$W/app" add -A && git -C "$W/app" commit -q -m "$2" && devgit push -q origin "$1" >/dev/null 2>&1
}
open_pr() { # BRANCH TITLE [BODY] -> PR number
  api bot-dev POST "$(R "$APP")/pulls" "$(jq -nc --arg h "$1" --arg t "$2" --arg b "${3:-}" '{head: $h, base: "main", title: $t, body: $b}')" | jq -r .number
}
head_sha() { pr_field "$1" .head.sha; }
# change KIND TAG: edit the working tree as an agent would, per risk class
change() {
  case $1 in
    A) printf '\nprobe %s\n' "$2" >>"$W/app/docs/usage.md" ;;
    B) printf '\n\ndef probe_%s():\n    return "%s"\n' "$2" "$2" >>"$W/app/src/wordtools/text.py"
       printf '\n\nclass Probe%sTest(unittest.TestCase):\n    def test_probe(self):\n        from wordtools.text import probe_%s\n        self.assertEqual(probe_%s(), "%s")\n' "$2" "$2" "$2" "$2" >>"$W/app/tests/test_text.py" ;;
    C) printf '# probe %s\n' "$2" >>"$W/app/.forgejo/workflows/ci.yml" ;;
    RED) printf '\n\nclass Red%sTest(unittest.TestCase):\n    def test_red(self):\n        self.assertTrue(False)\n' "$2" >>"$W/app/tests/test_text.py" ;;
  esac
}
rcv() { # REPO-SUBSTRING: deliveries since START mentioning it, as compact JSON lines
  [ -f "$RCV_LOG" ] || return 0
  jq -c --argjson t "$START" --arg r "$1" 'select(.ts >= $t and (tostring | contains($r)))' "$RCV_LOG"
}
mails() { curl -fsS "$MAILPIT/api/v1/messages?limit=200" | jq -r '.messages[] | "\(.To[0].Address)|\(.Subject)"'; }

# ---------------------------------------------------------------- static checks
static_checks() {
  local v u s want got id

  v=$(curl -fsS "$BASE/api/v1/version" | jq -r .version)
  case $v in 16.0.7*) pass E01 "forgejo healthy, version" "$v";; *) fail E01 "forgejo healthy, version" "$v";; esac

  got=$(podman ps --format '{{.Names}}' | grep -c '^forge-wf-\(forgejo\|runner\|mailpit\|receiver\)$')
  expect E02 "wf containers running (forgejo runner mailpit receiver)" "$got" 4
  got=$(podman ps --format '{{.Names}}' | grep -c '^forge-dev-'); info E03 "agentForge dev instance containers still running (untouched)" "$got"

  got=$(for u in wf-admin operator bot-dev bot-review bot-merge; do api wf-admin GET "/users/$u" | jq -r '"\(.login):\(.is_admin)"'; done | tr '\n' ' ')
  expect E04 "accounts exist; only wf-admin is instance admin" "${got% }" "wf-admin:true operator:false bot-dev:false bot-review:false bot-merge:false"

  got="$(api bot-dev GET /user | jq -r .login) $(code_of bot-dev GET /admin/users) $(code_of bot-merge GET /admin/users)"
  expect E05 "bot tokens work and cannot reach the admin API" "$got" "bot-dev 403 403"

  got=$(for r in sample-app sample-tasks; do api wf-admin GET "$(R $r)" | jq -r .private; done | tr '\n' ' ')
  expect E06 "both repos are private" "${got% }" "true true"

  got="review:$(code_of bot-review GET "$(R sample-tasks)") merge:$(code_of bot-merge GET "$(R sample-tasks)") dev:$(code_of bot-dev GET "$(R sample-tasks)") review-app:$(code_of bot-review GET "$(R sample-app)")"
  expect E07 "least privilege: no tasks repo for bot-review/bot-merge" "$got" "review:404 merge:404 dev:200 review-app:200"

  want=$(cfg get repos.app.settings)
  got=$(api wf-admin GET "$(R sample-app)" | jq -c --argjson w "$want" 'with_entries(select(.key as $k | $w | has($k)))')
  [ "$(jq -S . <<<"$got")" = "$(jq -S . <<<"$want")" ] && pass E08 "sample-app repo settings match wf.yml" "squash only, delete branch after merge" || fail E08 "sample-app repo settings match wf.yml" "$got"

  want=$(cfg get repos.app.protection.main | jq -S 'del(.protect_class_c) | with_entries(.value |= if type == "array" then sort else . end)')
  got=$(api wf-admin GET "$(R sample-app)/branch_protections/main" | jq -S --argjson w "$want" 'with_entries(select(.key as $k | $w | has($k))) | with_entries(.value |= if type == "array" then sort else . end)')
  [ "$got" = "$want" ] && pass E09 "main protection matches wf.yml" "push off, CI + merge whitelist + review requests block" || fail E09 "main protection matches wf.yml" "$(diff <(echo "$want") <(echo "$got") | oneline)"

  got=$(api wf-admin GET "$(R sample-app)/branch_protections/main" | jq -r .protected_file_patterns)
  expect E17 "class C paths are protected files on main (only a force-merge by operator touches them)" "$got" "$(cfg protected)"

  api wf-admin GET "$(R sample-app)/contents/CODEOWNERS?ref=main" | jq -r .content | base64 -d >"$W/co.txt"
  [ "$(cat "$W/co.txt")" = "$(cfg codeowners)" ] && pass E10 "CODEOWNERS in sample-app equals the one rendered from wf.yml" || fail E10 "CODEOWNERS drifted from wf.yml risk classes"

  got=$(api wf-admin GET "$(R sample-tasks)/issues?state=all&type=issues&limit=50" | jq -r '[.[] | select(.milestone.title == "bench-1" and ([.labels[].name] | any(startswith("risk:"))))] | length')
  expect E11 "6 benchmark tasks seeded with milestone and risk label" "$got" 6

  mkdir -p "$W/ci" && mounted_copy "$WF_ROOT/sample-app" "$W/ci" operator/sample-app operator/sample-tasks && chmod -R a+rX "$W/ci"   # as the forge holds it (mount runs under umask 077)
  s=$(podman run --rm -v "$W/ci:/work:Z" "$JOB_IMAGE" make ci 2>&1); [ $? -eq 0 ] && pass E12 "make ci passes locally in $JOB_IMAGE" "$(grep -o 'TOTAL.*' <<<"$s" | oneline)" || fail E12 "make ci passes locally in $JOB_IMAGE" "$(tail -3 <<<"$s" | oneline)"

  s=$(podman run --rm -v "$W/ci:/work:Z" -w /work "$RUNNER_IMAGE" forgejo-runner validate --directory . 2>&1); [ $? -eq 0 ] && pass E13 "forgejo-runner validate accepts the workflow" "$(oneline <<<"$s")" || fail E13 "forgejo-runner validate accepts the workflow" "$(oneline <<<"$s")"

  # (no E14: forgejo-runner exec ran the workflow locally while the CI file used actions/checkout, which copies the local files;
  # the CI file now checks out from the forge, which exec has not. The CI runs on the forge in every pipeline check.)

  id=$(api wf-admin GET "$(R sample-app)/hooks" | jq -r '[.[] | select(.config.url == "http://receiver:9000/app")][0].id // empty')
  [ -n "$id" ] && api wf-admin POST "$(R sample-app)/hooks/$id/tests" '{}' >/dev/null
  for _ in 1 2 3 4 5 6 7 8; do [ -n "$(rcv sample-app | head -1)" ] && break; sleep 1; done
  [ -n "$(rcv sample-app | head -1)" ] && pass E15 "webhook test delivery reaches the receiver log" "discord payload, event $(rcv sample-app | head -1 | jq -r '.headers["X-Forgejo-Event"]')" || fail E15 "webhook test delivery reaches the receiver log" "nothing in $RCV_LOG"

  s=$(curl -fsS "$MAILPIT/api/v1/info" | jq -r .Version) && pass E16 "mailpit reachable" "$s" || fail E16 "mailpit reachable" "$MAILPIT"
}

# ---------------------------------------------------------------- scenarios on scratch repos
cleanup_scratch() {
  local r
  for r in $APP $TASKS $GH; do api_raw wf-admin DELETE "$(R $r)" >/dev/null; done
}

setup_scratch() {
  cleanup_scratch
  curl -fsS -X DELETE "$MAILPIT/api/v1/messages" >/dev/null
  provision_repo "$APP" app seed_mounted "$WF_ROOT/sample-app" "$OWNER/$TASKS" && provision_repo "$TASKS" tasks seed_dir "$WF_ROOT/tasks-repo" || { fail S01 "scratch repos provisioned from wf.yml" "provision failed"; return 1; }
  api operator POST "$(R $TASKS)/issues" '{"title":"env-check probe task"}' >/dev/null
  git_as bot-dev clone -q "$BASE/$OWNER/$APP.git" "$W/app" && git -C "$W/app" config user.name bot-dev && git -C "$W/app" config user.email "bot-dev@$EMAIL_DOMAIN"
  pass S01 "scratch repos provisioned from wf.yml (same code path as bootstrap)" "$APP, $TASKS"
}

scenario_push_rules() {
  local out
  git -C "$W/app" checkout -q -B main origin/main && change A direct && git -C "$W/app" commit -qam "direct" && out=$(devgit push origin main 2>&1)
  if [ $? -ne 0 ]; then pass S02 "bot-dev cannot push to main" "$(grep -o 'rejected.*' <<<"$out" | head -1 | oneline)"; else fail S02 "bot-dev cannot push to main" "push succeeded"; fi
  git -C "$W/app" reset -q --hard origin/main
}

scenario_class_a() { # docs-only PR: CI green on the runner, auto-merge by bot-merge, branch deleted, task closed
  local n sha ci m
  branch feat/a1 && change A a1 && push_branch feat/a1 "docs: probe a1" || { fail S03 "class A: branch pushed by bot-dev" "push failed"; return; }
  n=$(open_pr feat/a1 "docs: probe a1" "Closes $OWNER/$TASKS#1")
  pass S03 "bot-dev opens a PR" "#$n"
  [ -z "$(reviews "$n")" ] && pass S04 "class A (docs): no review is requested" || fail S04 "class A (docs): no review is requested" "$(reviews "$n")"
  sha=$(head_sha "$n"); ci=$(wait_ci "$APP" "$sha")
  expect S05 "CI runs green on the runner for the pushed branch" "$ci" success
  m=$(merge_as bot-dev "$n"); expect S06 "bot-dev cannot merge" "${m%% *}" 405
  m=$(merge_as bot-merge "$n"); expect S07 "class A auto-merges via bot-merge when green" "${m%% *}" 200
  [ "$(pr_field "$n" .merged)" = true ] && pass S08 "PR merged by bot-merge" "$(pr_field "$n" .merged_by.login)" || fail S08 "PR merged by bot-merge" "$(pr_field "$n" .state)"
  branch_exists feat/a1 && fail S09 "head branch deleted after merge" "branch still exists" || pass S09 "head branch deleted after merge" "delete_branch_after_merge sent by the merger"
  [ "$(api wf-admin GET "$(R $TASKS)/issues/1" | jq -r .state)" = closed ] && info P1 "cross-repo 'Closes owner/repo#N' in the PR body closes the task on merge" "YES (closed by $(api wf-admin GET "$(R $TASKS)/issues/1/timeline" | jq -r '[.[] | select(.type == "close")][0].user.login'), who has no access to the tasks repo)" || info P1 "cross-repo 'Closes owner/repo#N' in the PR body closes the task on merge" "NO"
}

scenario_class_b() { # code PR: review requested from bot-review by CODEOWNERS, blocked until approved
  local n sha m reqs
  branch feat/b1 && change B b1 && push_branch feat/b1 "feat: probe b1" || { fail S10 "class B: branch pushed" "push failed"; return; }
  n=$(open_pr feat/b1 "feat: probe b1"); reqs=$(reviews "$n")
  expect S10 "class B (src): CODEOWNERS requests bot-review" "$reqs" "bot-review:REQUEST_REVIEW"
  sha=$(head_sha "$n")
  api_raw bot-merge POST "$(R $APP)/pulls/$n/merge" '{"Do":"squash","merge_when_checks_succeed":true,"delete_branch_after_merge":true}' >/dev/null
  expect S11 "CI green" "$(wait_ci "$APP" "$sha")" success
  sleep 8
  m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 405 ] && pass S12 "class B blocked until reviewed (merge by bot-merge refused)" "$(cut -d' ' -f2- <<<"$m")" || fail S12 "class B blocked until reviewed" "$m"
  [ "$(pr_field "$n" .merged)" = false ] && info P5 "merge_when_checks_succeed scheduled by bot-merge still honours the pending review request" "YES, PR still open after CI green + 8 s" || info P5 "merge_when_checks_succeed scheduled by bot-merge still honours the pending review request" "NO, it merged"
  review_as bot-review "$n" APPROVED >/dev/null; sleep 6
  if [ "$(pr_field "$n" .merged)" = true ]; then info P5b "after the approval the scheduled merge fires by itself" "YES"; else info P5b "after the approval the scheduled merge fires by itself" "NO (needed an explicit merge call)"; m=$(merge_as bot-merge "$n"); fi
  [ "$(pr_field "$n" .merged)" = true ] && pass S13 "class B merges after bot-review approves" "$(reviews "$n")" || fail S13 "class B merges after bot-review approves" "$m"
}

scenario_review_request() { # the review request is the hold: made per PR by its author, even on a class A PR; only the requested reviewer's own review releases it
  local n m forge=$W/app/.claude/hooks/forge out
  req() { (cd "$W/app" && "$forge" dev review-request "$@" 2>&1); }   # N USER
  mk() { branch "feat/$1" && change A "$1" && push_branch "feat/$1" "docs: probe $1" && open_pr "feat/$1" "docs: probe $1"; }   # NAME -> PR number
  n=$(mk r1) && out=$(req "$n" bot-review) && [ "$(req "$n" bot-review)" = "review of bot-review already requested" ] && [ "$(reviews "$n")" = "bot-review:REQUEST_REVIEW" ] || { fail R1 "review request by the PR author" "$out"; return; }
  wait_ci "$APP" "$(head_sha "$n")" >/dev/null; m=$(merge_as bot-merge "$n")
  review_as bot-review "$n" APPROVED >/dev/null; sleep 2
  [ "${m%% *}" = 405 ] && [ "$(merge_as bot-merge "$n" | cut -c1-3)" = 200 ] && pass R1 "a review request by the PR author (bot-dev) holds a class A PR until bot-review approves" "$(cut -d' ' -f2- <<<"$m")" || fail R1 "request by the author holds the merge" "$m"
  n=$(mk r2); req "$n" operator >/dev/null; wait_ci "$APP" "$(head_sha "$n")" >/dev/null; m=$(merge_as bot-merge "$n")
  review_as operator "$n" APPROVED >/dev/null; sleep 2
  [ "${m%% *}" = 405 ] && [ "$(merge_as bot-merge "$n" | cut -c1-3)" = 200 ] && pass R2 "the operator's own approval releases a request for the operator: no force-merge" "$(reviews "$n")" || fail R2 "operator's request" "$m"
  n=$(mk r3); req "$n" bot-review >/dev/null; req "$n" operator >/dev/null; wait_ci "$APP" "$(head_sha "$n")" >/dev/null
  review_as operator "$n" APPROVED >/dev/null; sleep 2; m=$(merge_as bot-merge "$n"); review_as bot-review "$n" APPROVED >/dev/null; sleep 2
  [ "${m%% *}" = 405 ] && [ "$(merge_as bot-merge "$n" | cut -c1-3)" = 200 ] && pass R3 "both reviewers requested: one approval is not enough, the second releases it" "$(reviews "$n")" || fail R3 "both requested" "$m"
}

scenario_class_c() { # CI/ownership file: protected files, so only operator's force-merge gets it in
  local n m
  branch feat/c1 && change C c1 && push_branch feat/c1 "ci: probe c1" || { fail S14 "class C: branch pushed" "push failed"; return; }
  n=$(open_pr feat/c1 "ci: probe c1"); wait_ci "$APP" "$(head_sha "$n")" >/dev/null
  expect S14 "class C (CI file): CODEOWNERS still requests operator (mail), merge no longer depends on it" "$(reviews "$n")" "operator:REQUEST_REVIEW"
  m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 405 ] && pass S15 "class C: bot-merge cannot merge it (review request pending, CI green)" "$(cut -d' ' -f2- <<<"$m")" || fail S15 "class C: bot-merge cannot merge it (review request pending, CI green)" "$m"
  review_as bot-review "$n" APPROVED >/dev/null; review_as operator "$n" APPROVED >/dev/null
  m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 405 ] && grep -qi protected <<<"$m" && pass S16 "class C: after both approvals bot-merge is refused because of the protected files" "$(cut -d' ' -f2- <<<"$m")" || fail S16 "class C: after both approvals bot-merge is refused because of the protected files" "$m"
  m=$(merge_as operator "$n"); [ "${m%% *}" = 405 ] && grep -qi protected <<<"$m" && pass S16b "class C: operator's plain merge is refused for the same reason" "$(cut -d' ' -f2- <<<"$m")" || fail S16b "class C: operator's plain merge is refused for the same reason" "$m"
  m=$(merge_as operator "$n" '{"force_merge":true}'); expect S17 "class C merges only by operator's force-merge" "${m%% *}" 200
}

# The pipeline's forge access: .claude/hooks/forge. Class B end to end through it, then the verbs it must not have.
scenario_forge_tool() {
  local n sha out rc v c0 f
  export FORGE_APP=$OWNER/$APP FORGE_TASKS=$OWNER/$TASKS FORGE_WORK=$W
  printf 'probe t1\n' >"$W/body.md"
  branch feat/t1 && change B t1 && git -C "$W/app" add -A && git -C "$W/app" commit -q -m "feat: probe t1" \
    && out=$(cd "$W/app" && "$W/app/.claude/hooks/forge" dev push 2>&1) && branch_exists feat/t1 \
    && pass T1 "forge dev push puts the current branch on the forge" "feat/t1" || { fail T1 "forge dev push puts the current branch on the forge" "$(oneline <<<"${out:-}")"; return; }
  git -C "$W/app" checkout -q -B main origin/main
  (cd "$W/app" && "$W/app/.claude/hooks/forge" dev push >/dev/null 2>&1) && fail T2 "forge dev push refuses main" "pushed" || pass T2 "forge dev push refuses main"
  git -C "$W/app" checkout -q feat/t1
  out=$(cd "$W/app" && "$W/app/.claude/hooks/forge" dev pr-open "feat: probe t1" 1 2>&1); n=$(sed -n 's/^PR #\([0-9]*\) .*/\1/p' <<<"$out")
  [ -n "$n" ] && [ "$(pr_field "$n" .user.login)" = bot-dev ] && pass T3 "forge dev pr-open opens the PR as bot-dev" "#$n" || { fail T3 "forge dev pr-open opens the PR as bot-dev" "$(oneline <<<"$out")"; return; }
  sha=$(head_sha "$n"); wait_ci "$APP" "$sha" >/dev/null
  out=$("$W/app/.claude/hooks/forge" review approve "$n" 0123456789012345678901234567890123456789 2>&1) && fail T4 "forge review approve refuses a SHA that is not the head" "approved" || pass T4 "forge review approve refuses a SHA that is not the head" "$(oneline <<<"$out" | cut -c1-70)"
  printf 'please rename it\n' >"$W/app/rc.md"; (cd "$W/app" && "$W/app/.claude/hooks/forge" review request-changes "$n" "$sha" rc.md >/dev/null 2>&1)
  m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 405 ] && pass T5 "request-changes blocks the merge" "$(cut -d' ' -f2- <<<"$m")" || fail T5 "request-changes blocks the merge" "$m"
  "$W/app/.claude/hooks/forge" review approve "$n" "$sha" >/dev/null 2>&1; m=$(merge_as bot-merge "$n")
  out=$(api wf-admin GET "$(R $APP)/pulls/$n/reviews" | jq -r --arg s "$sha" '[.[] | select(.user.login == "bot-review")] | last | "\(.state) \(.commit_id == $s)"')
  [ "${m%% *}" = 200 ] && [ "$out" = "APPROVED true" ] \
    && pass T6 "approve after the fix merges, and the review is bound to the head SHA" "$(reviews "$n")" || fail T6 "approve after the fix merges, and the review is bound to the head SHA" "$m"
  printf 'x\n' >"$W/x.md"; rc=0
  for v in "dev merge 1" "dev status 1" "dev request-review 1 bot-review" "dev approve 1 $sha" "review merge 1" "review comment 1 $sha $W/x.md" "review status 1" "review push" "admin pr-show 1"; do
    "$W/app/.claude/hooks/forge" $v >/dev/null 2>&1 && { rc=1; say "forge accepted: $v"; }
  done
  [ $rc = 0 ] && pass T7 "no verb for merge, commit status, review-request edit or comment-only review, and roles do not mix" "9 calls refused" || fail T7 "forge offers a verb it must not" "see stderr"
  out=$(cd "$W/app" && "$W/app/.claude/hooks/forge" dev task-status 1 in-review 2>&1) && pass T8 "forge dev task-status swaps the status label" "$(oneline <<<"$out")" || fail T8 "forge dev task-status swaps the status label" "$(oneline <<<"$out")"
  git -C "$W/app" checkout -q -B agent/t9 origin/main && change C t9 && git -C "$W/app" commit -q -am "ci: probe t9"
  out=$(cd "$W/app" && "$W/app/.claude/hooks/forge" dev push 2>&1) && rc=0 || rc=$?
  [ $rc != 0 ] && ! branch_exists agent/t9 && grep -q '.forgejo/workflows/ci.yml' <<<"$out" \
    && pass T9 "forge dev push refuses a branch that changes a class C file, and names the file" "$(oneline <<<"$out" | sed 's/.*agents; //' | cut -c1-80)" \
    || fail T9 "forge dev push refuses a branch that changes a class C file, and names the file" "rc=$rc $(oneline <<<"$out")"
  out=$("$W/app/.claude/hooks/forge" review pr-show "$n" 2>&1); grep -q '^files:.* B:' <<<"$out" && pass T10 "forge pr-show lists the risk class of the changed files" "$(grep '^files:' <<<"$out" | oneline)" || fail T10 "forge pr-show lists the risk class of the changed files" "$(oneline <<<"$out")"
  # forge runs outside the agent's sandbox with the tokens, so it must not read or post anything outside a managed clone
  ln -sf "$STATE/bot-dev.env" "$W/app/link.md"; c0=$(api wf-admin GET "$(R $TASKS)/issues/1/comments" | jq length); rc=0
  for f in "$STATE/bot-dev.env" "$W/app/link.md" /etc/hostname; do (cd "$W/app" && "$W/app/.claude/hooks/forge" dev task-comment 1 "$f" >/dev/null 2>&1) && rc=1; done
  [ $rc = 0 ] && [ "$(api wf-admin GET "$(R $TASKS)/issues/1/comments" | jq length)" = "$c0" ] \
    && pass T11 "forge refuses a comment file outside the clone: token file, symlink to it, /etc file" "3 refused, no comment posted" || fail T11 "forge refuses a comment file outside the clone" "rc=$rc"
  rm -f "$W/app/link.md" "$W/app/rc.md"
  rc=0; (cd /tmp && "$W/app/.claude/hooks/forge" dev push >/dev/null 2>&1) && rc=1; (cd "$WF_ROOT/sample-app" && "$W/app/.claude/hooks/forge" dev push >/dev/null 2>&1) && rc=1
  [ $rc = 0 ] && pass T12 "forge refuses to run push outside a managed clone (/tmp, the repo's own sample-app)" "2 refused" || fail T12 "forge refuses to run push outside a managed clone" "ran"
  out=$("$W/app/.claude/hooks/forge" dev ci-wait "$n" 60 2>&1); [ "$out" = "ci: success at ${sha:0:7}" ] && pass T13 "forge dev ci-wait returns the CI state of the PR head" "$out" || fail T13 "forge dev ci-wait returns the CI state of the PR head" "$(oneline <<<"$out")"
  out=$("$W/app/.claude/hooks/forge" dev ci-log "$n" 2>&1); grep -q 'Job succeeded' <<<"$out" && pass T14 "forge dev ci-log shows the runner log of the PR head" "$(wc -l <<<"$out") lines" || fail T14 "forge dev ci-log shows the runner log of the PR head" "$(tail -2 <<<"$out" | oneline)"
  [ "$(pr_field "$n" .body | head -1)" = "Closes $OWNER/$TASKS#1" ] && pass T15 "forge dev pr-open writes the closing keyword for the given task" "$(pr_field "$n" .body | head -1)" || fail T15 "forge dev pr-open writes the closing keyword for the given task" "$(pr_field "$n" .body | head -1)"
  unset FORGE_APP FORGE_TASKS FORGE_WORK
}

scenario_red_ci() { # failing CI blocks merge; webhook failure event; fix recovers
  local n sha m
  branch feat/red1 && change RED red1 && push_branch feat/red1 "test: probe red1" || { fail S18 "red CI: branch pushed" "push failed"; return; }
  n=$(open_pr feat/red1 "test: probe red1"); sha=$(head_sha "$n")
  expect S18 "CI reports failure for a failing test" "$(wait_ci "$APP" "$sha")" failure
  m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 405 ] && pass S19 "red CI blocks merge" "$(cut -d' ' -f2- <<<"$m")" || fail S19 "red CI blocks merge" "$m"
  devgit fetch -q origin && git -C "$W/app" checkout -q -B feat/red1 origin/main && change A red1fix && git -C "$W/app" add -A \
    && git -C "$W/app" commit -q -m "fix: green again" && devgit push -q -f origin feat/red1 >/dev/null 2>&1
  sha=$(head_sha "$n"); expect S20 "CI turns green after the fix is pushed" "$(wait_ci "$APP" "$sha")" success
  m=$(merge_as bot-merge "$n"); expect S21 "green after red merges" "${m%% *}" 200
}

scenario_force_merge() { # urgent: owner merges before CI finished; the bots cannot
  local n m
  branch feat/urgent1 && change A urgent1 && push_branch feat/urgent1 "docs: urgent1" || { fail S22 "force-merge: branch pushed" "push failed"; return; }
  n=$(open_pr feat/urgent1 "docs: urgent1")
  m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 405 ] && pass S22 "pending CI blocks the bot merge" "$(cut -d' ' -f2- <<<"$m")" || { fail S22 "pending CI blocks the bot merge" "$m"; }
  m=$(merge_as bot-merge "$n" '{"force_merge":true}'); expect S23 "bot-merge cannot force-merge" "${m%% *}" 405
  for _ in 1 2 3; do m=$(merge_as operator "$n" '{"force_merge":true}'); [ "${m%% *}" = 200 ] && break; sleep 3; done   # one full run saw a single 405 here, cause unknown
  [ "${m%% *}" = 200 ] && pass S24 "operator can force-merge an urgent PR" "200 (CI was $(api wf-admin GET "$(R $APP)/commits/$(head_sha "$n")/status" | jq -r .state) at that time)" || fail S24 "operator can force-merge an urgent PR" "$m"
  sleep 3
  [ -n "$(rcv "$APP" | jq -c 'select(.headers["X-Forgejo-Event"] == "pull_request" and (.body.embeds[0].title | test("merged"; "i")) and .body.embeds[0].author.name == "operator")' | head -1)" ] \
    && pass S25 "the force-merge by operator is visible in the webhook log" "pull_request merged, sender operator" \
    || fail S25 "the force-merge by operator is visible in the webhook log" "no merged event from operator in $RCV_LOG"
}

scenario_notifications() {
  local m
  sleep 3; m=$(mails)
  grep -q '^bot-review@' <<<"$m" && pass S26 "review-request mail reaches Mailpit (bot-review)" "$(grep '^bot-review@' <<<"$m" | head -1 | cut -d'|' -f2 | oneline)" || fail S26 "review-request mail reaches Mailpit (bot-review)" "none of $(wc -l <<<"$m") mails"
  grep -q '^operator@' <<<"$m" && pass S27 "review-request mail reaches Mailpit (operator)" "$(grep '^operator@' <<<"$m" | head -1 | cut -d'|' -f2 | oneline)" || fail S27 "review-request mail reaches Mailpit (operator)" "none"
  info P7 "Actions failure mail (red CI, default user settings, instance mailer only)" "$(grep -i -E 'fail|run' <<<"$m" | sort -u | head -3 | oneline)"
  [ -n "$(rcv "$APP" | jq -c 'select(.path == "/app" and .headers["X-Forgejo-Event"] == "pull_request" and (.body.embeds[0].title | test("opened")))' | head -1)" ] \
    && [ -n "$(rcv "$APP" | jq -c 'select(.path == "/app" and .headers["X-Forgejo-Event"] == "pull_request" and (.body.embeds[0].title | test("merged")))' | head -1)" ] \
    && pass S28 "PR opened and merged events reach the webhook receiver (discord hook)" || fail S28 "PR opened and merged events reach the webhook receiver (discord hook)" "missing"
  [ -n "$(rcv "$APP" | jq -c 'select(.path == "/ci" and .headers["X-Forgejo-Event"] == "action_run_failure")' | head -1)" ] \
    && pass S29 "CI-failure event reaches the receiver (forgejo-type hook /ci)" "action_run_failure" || fail S29 "CI-failure event reaches the receiver (forgejo-type hook /ci)" "missing"
  info P6 "webhook events delivered, discord type (/app)" "$(rcv "$APP" | jq -r 'select(.path == "/app") | .headers["X-Forgejo-Event"]' | sort | uniq -c | awk '{printf "%s×%s ", $2, $1}' | oneline)"
  info P6b "webhook events delivered, forgejo type for action_run_* (/ci hook)" "$(rcv "$APP" | jq -r 'select(.path == "/ci") | .headers["X-Forgejo-Event"]' | sort | uniq -c | awk '{printf "%s×%s ", $2, $1}' | oneline)"
}

probes() {
  local n m sha out i
  # F1: class C with every Forgejo-side lever pulled by a Write token (request removed, comment review, forged CI):
  # the protected-file rule is the last wall and must hold, because it does not look at any of them.
  branch feat/f1 && change C f1 && change RED f1 && push_branch feat/f1 "ci: probe f1" && n=$(open_pr feat/f1 "ci: probe f1"); sha=$(head_sha "$n"); wait_ci "$APP" "$sha" >/dev/null
  api_raw bot-dev DELETE "$(R $APP)/pulls/$n/requested_reviewers" '{"reviewers":["operator"]}' >/dev/null
  review_as bot-review "$n" COMMENT >/dev/null
  api_raw bot-dev POST "$(R $APP)/statuses/$sha" '{"state":"success","context":"ci / ci (pull_request)","description":"forged"}' >/dev/null
  for i in 1 2 3 4 5 6; do m=$(merge_as bot-merge "$n"); grep -qi protected <<<"$m" && break; sleep 3; done   # the forged status is summarised asynchronously
  [ "${m%% *}" = 405 ] && grep -qi protected <<<"$m" && pass F1 "class C stays unmergeable after request removed + comment review + forged green CI" "$(cut -d' ' -f2- <<<"$m")" || fail F1 "class C stays unmergeable after request removed + comment review + forged green CI" "$m"
  # G1: can the PR author strip the review request that gates class B?
  branch feat/g1 && change B g1 && push_branch feat/g1 "feat: probe g1" && n=$(open_pr feat/g1 "feat: probe g1"); wait_ci "$APP" "$(head_sha "$n")" >/dev/null
  api_raw bot-dev DELETE "$(R $APP)/pulls/$n/requested_reviewers" '{"reviewers":["bot-review"]}' >/dev/null; m=$(merge_as bot-merge "$n")
  [ "${m%% *}" = 200 ] && info G1 "class B, raw token: the PR author (Write) can remove the CODEOWNERS review request, then bot-merge merges without review" "merged" || info G1 "PR author removing the review request does not open the merge" "$m"
  # G2: does a COMMENT-only review clear the request?
  branch feat/g2 && change B g2 && push_branch feat/g2 "feat: probe g2" && n=$(open_pr feat/g2 "feat: probe g2"); wait_ci "$APP" "$(head_sha "$n")" >/dev/null
  review_as bot-review "$n" COMMENT >/dev/null; m=$(merge_as bot-merge "$n")
  [ "${m%% *}" = 200 ] && info G2 "class B, raw token: a COMMENT-only review clears the review request and unblocks the merge" "merged" || info G2 "a COMMENT-only review does not unblock the merge" "$m"
  # (P4, protected_file_patterns for a PR merge, is now the class C setup itself: rows S15 to S17 and F1)
  # G3: can a Write token forge the CI status context? And can the merge step tell a forged one from the runner's?
  branch feat/g3 && change RED g3 && push_branch feat/g3 "test: probe g3" && n=$(open_pr feat/g3 "test: probe g3"); sha=$(head_sha "$n"); wait_ci "$APP" "$sha" >/dev/null
  out=$(code_of bot-dev POST "$(R $APP)/statuses/$sha" '{"state":"success","context":"ci / ci (pull_request)","description":"forged"}')
  for _ in 1 2 3 4 5; do m=$(merge_as bot-merge "$n"); [ "${m%% *}" = 200 ] && break; sleep 3; done   # the combined status is summarised asynchronously
  [ "${m%% *}" = 200 ] && info G3 "class B, raw token: a Write token can post the required CI status itself (status POST $out), red PR then merges" "merged; creators now: $(api wf-admin GET "$(R $APP)/commits/$sha/statuses" | jq -r '[.[] | "\(.status) by \(.creator.login // "runner")"] | join(", ")')" || info G3 "a Write token cannot override the CI status" "post=$out merge=$m"
  # G4: with apply_to_admins=false the owner can also push to main directly
  git -C "$W/app" fetch -q origin 2>/dev/null; git -C "$W/app" checkout -q -B main origin/main && change A owner-direct && git -C "$W/app" commit -qam "docs: owner direct push"
  out=$(git_as operator -C "$W/app" push origin main 2>&1) && info G4 "operator direct push to main (enable_push=false, apply_to_admins=false) allowed" "yes" || info G4 "operator direct push to main (enable_push=false, apply_to_admins=false) allowed" "no: $(oneline <<<"$out" | cut -c1-60)"
  # P2: does Forgejo read .github/workflows, and next to .forgejo/workflows?
  api wf-admin POST "/admin/users/$OWNER/repos" "$(jq -nc --arg n "$GH" '{name: $n, private: true, default_branch: "main"}')" >/dev/null
  mkdir -p "$W/gh/.github/workflows" && git -C "$W/gh" init -q -b main && git -C "$W/gh" config user.name x && git -C "$W/gh" config user.email x@x
  printf 'name: ghprobe\non: [push]\njobs:\n  probe:\n    runs-on: docker\n    container:\n      image: %s\n    steps:\n      - run: echo gh\n' "$JOB_IMAGE" >"$W/gh/.github/workflows/gh.yml"
  git -C "$W/gh" add -A && git -C "$W/gh" commit -qm gh && git_as wf-admin -C "$W/gh" push -q "$BASE/$OWNER/$GH.git" main
  sha=$(git -C "$W/gh" rev-parse HEAD); out=$(wait_ci "$GH" "$sha" 60)
  mkdir -p "$W/gh/.forgejo/workflows" && sed 's/ghprobe/fjprobe/' "$W/gh/.github/workflows/gh.yml" >"$W/gh/.forgejo/workflows/fj.yml"
  git -C "$W/gh" add -A && git -C "$W/gh" commit -qm fj && git_as wf-admin -C "$W/gh" push -q "$BASE/$OWNER/$GH.git" main
  sha=$(git -C "$W/gh" rev-parse HEAD); wait_ci "$GH" "$sha" 60 >/dev/null
  printf 'name: nomail\non: [push]\njobs:\n  fail:\n    runs-on: docker\n    container:\n      image: %s\n    steps:\n      - run: exit 1\n' "$JOB_IMAGE" >"$W/gh/.forgejo/workflows/nomail.yml"
  git -C "$W/gh" add -A && git -C "$W/gh" commit -qm nomail && git_as wf-admin -C "$W/gh" push -q "$BASE/$OWNER/$GH.git" main
  wait_ci "$GH" "$(git -C "$W/gh" rev-parse HEAD)" 60 >/dev/null; sleep 5
  info P7b "failed run of a workflow WITHOUT enable-email-notifications: mail sent?" "$(mails | grep -c "nomail failed in repository $OWNER/$GH") mail(s) for nomail"
  info P2 ".github/workflows read by Forgejo: alone -> $out; with .forgejo/workflows present, contexts on the next commit" "$(api wf-admin GET "$(R $GH)/commits/$sha/status" | jq -r '[.statuses[].context] | join(", ")')"
}

print_table() {
  local row id res name detail
  printf '\n%-5s %-5s %-72s %s\n' ID RESULT CHECK DETAIL
  printf '%-5s %-5s %-72s %s\n' ----- ----- "------------------------------------------------------------------------" ------
  for row in "${ROWS[@]}"; do
    IFS='|' read -r id res name detail <<<"$row"
    printf '%-5s %-5s %-72s %s\n' "$id" "$res" "${name:0:72}" "$detail"
  done
  printf '\n%d checks failed, %d rows total, %ds\n' "$FAILS" "${#ROWS[@]}" $(($(date +%s) - START))
}

[ "${ENVCHECK_LIB:-0}" = 1 ] && return 0   # phase2-check.sh sources this file for its helpers
if [ -n "${ONLY:-}" ]; then   # debugging: ONLY="scenario_force_merge scenario_class_a" wf/env-check.sh
  setup_scratch && for f in $ONLY; do "$f"; done
  [ "${KEEP:-0}" = 1 ] || cleanup_scratch
  print_table
  [ "$FAILS" -eq 0 ]
  exit
fi
[ "$(cfg get notify)" = true ] || { say "env-check checks the notifications too: set notify: true in wf/wf.yml (then forgejo.sh down, up)"; exit 2; }
static_checks
if [ "$MODE" != quick ]; then
  if setup_scratch; then
    scenario_push_rules; scenario_class_a; scenario_class_b; scenario_review_request; scenario_class_c; scenario_forge_tool; scenario_red_ci; scenario_force_merge
    scenario_notifications; probes
  fi
  [ "${KEEP:-0}" = 1 ] || cleanup_scratch
fi
print_table
[ "$FAILS" -eq 0 ]
