#!/bin/bash
# task.sh PROJECT_DIR new TITLE [--risk A|B|C] [--body TEXT]  |  prompt N  |  list: the operator's tasks of a project, issues of its tasks
# repository (.claude/wf.json), as the operator account. `new` prints the task number and the developer's prompt; `prompt N` prints
# `Task #N: <title>. <body>`, exactly what the operator hands the developer; `list` shows the open tasks with their labels.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); cmd=${2:-}; shift 2 || true
[ -f "$proj/.claude/wf.json" ] || { say "task.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
T=$(jq -r .tasks "$proj/.claude/wf.json")
prompt() { jq -r '"Task #\(.number): \(.title). \(.body)"' <<<"$1"; }
case $cmd in
  new)
    title=${1:?title}; shift; risk=B body=
    while [ $# -gt 0 ]; do case $1 in --risk) risk=${2:?A, B or C};; --body) body=${2:-};; *) say "task.sh: unknown option $1"; exit 2;; esac; shift 2; done
    [[ $risk =~ ^[ABC]$ ]] || { say "task.sh: risk is A, B or C"; exit 2; }
    ids=$(api operator GET "/repos/$T/labels?limit=50" | jq -c --arg r "risk:$risk" '[.[] | select(.name == $r or .name == "status:todo") | .id]')
    i=$(jq -nc --arg t "$title" --arg b "$body" --argjson l "$ids" '{title: $t, body: $b, labels: $l}' | api operator POST "/repos/$T/issues" -)
    say "created task #$(jq -r .number <<<"$i") (risk:$risk)"; prompt "$i";;
  prompt) n=${1:?task number}; prompt "$(api operator GET "/repos/$T/issues/$n")";;
  list) api operator GET "/repos/$T/issues?state=open&type=issues&limit=50" | jq -r '.[] | "#\(.number) [\([.labels[].name] | join(", "))] \(.title)"';;
  *) say "usage: task.sh PROJECT_DIR new TITLE [--risk A|B|C] [--body TEXT] | prompt N | list"; exit 2;;
esac
