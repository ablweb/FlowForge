#!/bin/bash
# bench.sh prepare | prompt | collect [--pt] [CHECKOUT]: the benchmark of the workflow, run through the app as a user would (no `claude -p`): one
# operator session hands the seeded tasks to the agents. CHECKOUT defaults to ~/Projects/wf-bench (made by prepare).
#   prepare  recreates sample-app and sample-tasks from host-forgejo.yml, lands task 5 itself (class C: the operator's change, no model),
#            makes the operator checkout and prints the operator prompt. Then open a session in CHECKOUT, default permission mode,
#            model claude-sonnet-5-5 (the model of the earlier tests), and give it the prompt.
#   collect  reads that session's subagent transcripts and the forge, and writes docs/data/bench-last.txt:
#            per task the PR, CI runs, reviews and outcome; per agent role (developer, reviewer) requests, tokens and cost at the
#            prices of docs/data/benchmarks.xml. The operator is not measured: its work is the user's overhead, not the workflow's.
#            Token columns are sums over all requests of a role, not context sizes (each request re-reads the cached context).
#   --pt     (prepare) the arm of the ponytail rules: the project gets the role pt-developer and the operator is told to start it in place of the
#            developer; collect counts its agents as the developer's and the table header names the arm. Without it, the developer arm.
set -uo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
WAIVE=; PT=; args=(); for a in "$@"; do case $a in --waive) WAIVE=1;; --pt) PT=1;; *) args+=("$a");; esac; done   # prompt --waive: the operator waives every review request, no reviewer
set -- "${args[@]:-}"
cmd=${1:-}; CO=${2:-$HOME/Projects/wf-bench}; P=$STATE/bench; mkdir -p "$P"
[ "$cmd" = prepare ] || { [ -z "$PT" ] && [ "$(cat "$P/arm" 2>/dev/null)" = pt ] && PT=1; }   # prompt and collect follow the arm prepare made
DEV=developer; [ -z "$PT" ] || DEV=pt-developer
owner=$(cfg get repos.app.owner); APP=$owner/$(cfg get sample.app) TASKS=$owner/$(cfg get sample.tasks)
AGENT_TASKS="1 2 3 4 6"   # task 5 is class C: landed by prepare

operator_prompt() { # the prompt the operator session is given
if [ -n "$WAIVE" ]; then cat <<EOF
You are the operator of this project. Hand the tasks below to the agents, one task at a time, in this order. For each task:
start the developer subagent (subagent_type $DEV) with exactly the prompt given and wait for it. Its finish shows the
pipeline's message: if it says the PR needs a review, do not start a reviewer: waive the review request yourself by running
\`$WF_ROOT/wf/waive.sh $CO N\` (N the PR number) and wait for it to report. Do not read or edit files yourself,
and do not do the pipeline's work. Finish with one line per task: the number, the PR and the outcome.
EOF
else cat <<EOF
You are the operator of this project. Hand the tasks below to the agents, one task at a time, in this order. For each task:
start the developer subagent (subagent_type $DEV) with exactly the prompt given and wait for it. Then ask the pipeline for its
word: run \`$WF_ROOT/wf/status.sh $CO --wait N\` (N the task number) and do what it says. The pipeline starts the reviewer itself.
If its word carries the reviewer's comments, send them to the same developer with SendMessage, wait for it and ask for the word again;
at most 2 such rounds. Do not read or edit files yourself, and do not do the pipeline's work. Finish with one line per task:
the number, the PR and the outcome.
EOF
fi
for n in $AGENT_TASKS; do
  i=$(api operator GET "/repos/$TASKS/issues/$n")
  printf '\nTask #%s (%s), developer prompt:\nTask #%s: %s. %s\n' "$n" "$(jq -r '[.labels[].name | select(startswith("risk:"))] | first' <<<"$i")" \
    "$n" "$(jq -r .title <<<"$i")" "$(jq -r .body <<<"$i")"
done
}

case $cmd in
  prepare)
    [ ! -e "$CO" ] || [ -e "$CO/.git/wf-bench" ] || { say "bench: $CO exists and is not a bench checkout; give another path"; exit 2; }
    for r in "$APP" "$TASKS"; do api_raw wf-admin DELETE "/repos/$r" >/dev/null; done
    "$WF_ROOT/wf/bootstrap.sh" >/dev/null 2>&1 && "$WF_ROOT/wf/seed-tasks.sh" >/dev/null 2>&1 || { say "bench: reset failed"; exit 1; }
    rm -rf "$CO" && git_as operator clone -q "$BASE/$APP.git" "$CO" && touch "$CO/.git/wf-bench" &&
      git -C "$CO" config user.name operator && git -C "$CO" config user.email "operator@$EMAIL_DOMAIN" && forge_checkout "$CO" "$APP" || { say "bench: no checkout"; exit 1; }
    sed -i 's/timeout-minutes: 10/timeout-minutes: 15/' "$CO/.forgejo/workflows/ci.yml"
    "$WF_ROOT/wf/land.sh" -C "$CO" --closes 5 "ci: raise the job timeout to 15 minutes" .forgejo/workflows/ci.yml >/dev/null || { say "bench: task 5 not landed"; exit 1; }
    git -C "$CO" checkout -q -- . && git_as operator -C "$CO" pull -q --ff-only origin main
    if [ -n "$PT" ]; then "$WF_ROOT/wf/apply.sh" "$CO" '.agents.roles["pt-developer"] = "implement"' >/dev/null && git_as operator -C "$CO" pull -q --ff-only origin main || { say "bench: the role pt-developer was not applied"; exit 1; }; echo pt >"$P/arm"; else echo developer >"$P/arm"; fi
    date +%s >"$P/start"; echo "$CO" >"$P/checkout"
    operator_prompt;;

  prompt) operator_prompt;;   # the operator prompt again

  collect)
    start=$(cat "$P/start") && CO=$(cat "$P/checkout") || { say "bench: run prepare first"; exit 2; }
    dir=$HOME/.claude/projects/$(tr '/.' '--' <<<"$CO")
    main=$(find "$dir" -maxdepth 1 -name '*.jsonl' -newermt "@$start" -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1 | cut -d' ' -f2)
    [ -z "${BENCH_SESSION:-}" ] || main=$dir/$BENCH_SESSION.jsonl   # BENCH_SESSION=ID: the operator session to read, when more than one ran since prepare
    [ -f "${main:-}" ] || { say "bench: no operator session in $dir since prepare"; exit 2; }
    subs=${main%.jsonl}/subagents
    PR=$(python3 -c "import json,xml.etree.ElementTree as E; p={x.get('type'): float(x.text) for x in E.parse('$WF_ROOT/docs/data/benchmarks.xml').iter('price')}; print(json.dumps(p))")
    usage() { # FILE: requests, tokens and cost of one transcript (each response once; prices per million tokens, from benchmarks.xml)
      jq -s '[.[] | select(.type == "assistant" and .message.usage)] | group_by(.message.id) | map(last.message) |
        {models: (map(.model) | unique), requests: length,
         input: (map(.usage.input_tokens) | add // 0), output: (map(.usage.output_tokens) | add // 0),
         cache_read: (map(.usage.cache_read_input_tokens) | add // 0),
         cw5: (map(.usage.cache_creation.ephemeral_5m_input_tokens // 0) | add // 0), cw1h: (map(.usage.cache_creation.ephemeral_1h_input_tokens // 0) | add // 0)}
        | .cost = ((.input * $p.input + .output * $p.output + .cache_read * $p["cache-read"] + .cw5 * $p["cache-write-5m"] + .cw1h * $p["cache-write-1h"]) / 1000000)' --argjson p "$PR" "$1"; }
    { for f in "$subs"/agent-*.jsonl; do
        [ -e "$f" ] || continue
        role=$(jq -r .agentType "${f%.jsonl}.meta.json" 2>/dev/null); [ "$role" != pt-developer ] || role=developer   # the ponytail arm: counted as the developer
        task=$(jq -rs 'map(select(.type == "user"))[0].message.content | if type == "string" then . else ([.[]? | select(.type == "text") | .text] | join(" ")) end' "$f" | grep -oiEm1 'task #[0-9]+' | tr -dc 0-9)
        usage "$f" | jq -c --arg r "$role" --arg t "$task" '. + {role: $r, task: ($t | tonumber? // null)}'
      done
      for f in "$STATE"/hook/review-"${APP//\//_}"-t*.usage; do   # the independent reviewer: headless sessions, their usage is kept by review-run.sh (a headless session is top-level: 1-hour cache writes)
        [ -e "$f" ] || continue; t=${f##*-t}; t=${t%.usage}
        jq -c --argjson p "$PR" --argjson t "$t" --argjson s "$start" 'select(.ts >= $s) | . + {role: "reviewer", task: $t, cost: ((.input * $p.input + .output * $p.output + .cache_read * $p["cache-read"] + .cw5 * $p["cache-write-5m"] + .cw1h * $p["cache-write-1h"]) / 1000000)}' "$f"
      done; } >"$P/usage.jsonl"
    jq -rs '[.[].models[]] | unique | map(select(. != "claude-sonnet-5-5")) | if length > 0 then "WARNING: priced as Sonnet, but other models ran: \(join(", "))" else empty end' "$P/usage.jsonl" >&2
    { echo "task|risk|pr|state|ci_runs|reviews|dev_requests|dev_cost|rev_requests|rev_cost|added|deleted"
      for n in 1 2 3 4 5 6; do
        i=$(api wf-admin GET "/repos/$TASKS/issues/$n")
        pr=$(api wf-admin GET "/repos/$APP/pulls?state=all&limit=50" | jq -r --arg n "$n" --arg t "$TASKS" '[.[] | select(.body | test($t + "#" + $n + "\\b"))] | first | .number // empty')
        if [ -n "$pr" ]; then
          pj=$(api wf-admin GET "/repos/$APP/pulls/$pr"); state=$(jq -r 'if .merged then "merged by " + .merged_by.login else .state end' <<<"$pj"); add=$(jq -r '.additions // "-"' <<<"$pj") del=$(jq -r '.deletions // "-"' <<<"$pj")   # added and deleted lines of the PR (tests included)
          runs=$(api wf-admin GET "/repos/$APP/actions/runs?limit=100" | jq --arg r "#$pr" '[.workflow_runs[] | select(.event == "pull_request" and .prettyref == $r)] | length')
          revs=$(api wf-admin GET "/repos/$APP/pulls/$pr/reviews" | jq -r '[.[] | select(.state != "REQUEST_REVIEW") | .state] | join(">") | if . == "" then "-" else . end')
        else state=none runs=0 revs=- add=- del=-; fi
        jq -rs --arg n "$n" --arg risk "$(jq -r '[.labels[].name | select(startswith("risk:"))] | first' <<<"$i")" --arg pr "${pr:--}" --arg s "$state" --arg c "$runs" --arg rv "$revs" --arg ad "$add" --arg de "$del" '
          (map(select(.task == ($n | tonumber))) | group_by(.role) | map({key: .[0].role, value: {r: (map(.requests) | add), c: (map(.cost) | add)}}) | from_entries) as $x
          | [$n, $risk, $pr, $s, $c, $rv, ($x.developer.r // 0), ($x.developer.c // 0 | . * 10000 | round / 10000), ($x.reviewer.r // 0), ($x.reviewer.c // 0 | . * 10000 | round / 10000), $ad, $de] | join("|")' "$P/usage.jsonl"
      done
      echo; echo "role|sessions|requests|input_sum|output_sum|cache_read_sum|cache_write_5m_sum|cache_write_1h_sum|cost_usd"
      jq -rs 'group_by(.role) | .[] | [.[0].role, length, (map(.requests) | add), (map(.input) | add), (map(.output) | add), (map(.cache_read) | add), (map(.cw5) | add), (map(.cw1h) | add), (map(.cost) | add | . * 10000 | round / 10000)] | map(tostring) | join("|")' "$P/usage.jsonl"
      jq -rs '["agents", length, (map(.requests) | add), (map(.input) | add), (map(.output) | add), (map(.cache_read) | add), (map(.cw5) | add), (map(.cw1h) | add), (map(.cost) | add | . * 10000 | round / 10000)] | map(tostring) | join("|")' "$P/usage.jsonl"
    } | column -t -s'|' >"$WF_ROOT/docs/data/bench-last.txt"
    printf '# bench.sh, %s, arm %s, operator session %s\n' "$(date +%F)" "$DEV" "$(basename "$main" .jsonl)" | cat - "$WF_ROOT/docs/data/bench-last.txt" >"$P/t" && mv "$P/t" "$WF_ROOT/docs/data/bench-last.txt"
    cat "$WF_ROOT/docs/data/bench-last.txt";;

  *) say "usage: bench.sh prepare|prompt|collect [--pt] [CHECKOUT]"; exit 2;;
esac
