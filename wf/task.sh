#!/bin/bash
# task.sh PROJECT_DIR new TITLE --target PATH... [--risk A|B|C] [--body TEXT]  |  prompt N  |  list: the operator's tasks of a project, issues
# of its tasks repository (.claude/wf.json), as the operator account. A task must name at least one target, a file or a folder of the
# project that exists (for a new file, its folder): the operator knows where the change goes, and the developer starts there instead
# of searching the project. The risk class follows from the targets (the highest class among them, --risk overrides). `new` prints the
# task number and the developer's prompt; `prompt N` prints `Task #N: <title>. <body>`, exactly what the operator hands the developer;
# `list` shows the open tasks with their labels.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); cmd=${2:-}; shift 2 || true
[ -f "$proj/.claude/wf.json" ] || { say "task.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
T=$(jq -r .tasks "$proj/.claude/wf.json")
prompt() { jq -r '"Task #\(.number): \(.title). \(.body)"' <<<"$1"; }
case $cmd in
  new)
    title=${1:?title}; shift; risk= body= targets=()
    while [ $# -gt 0 ]; do case $1 in --target) targets+=("${2:?a file or folder}");; --risk) risk=${2:?A, B or C};; --body) body=${2:-};; *) say "task.sh: unknown option $1"; exit 2;; esac; shift 2; done
    [ ${#targets[@]} -gt 0 ] || { say "task.sh: give at least one --target, a file or folder of the project (for a new file, its folder)"; exit 2; }
    for t in "${targets[@]}"; do
      [[ $t != /* && $t != *..* ]] && [ -e "$proj/${t%/}" ] || { say "task.sh: target '$t' is not a file or folder of the project (relative path, it must exist)"; exit 2; }
    done
    cls=$(for t in "${targets[@]}"; do t=${t%/}; [ -d "$proj/$t" ] && t=$t/_; echo "$t"; done | python3 "$proj/.claude/hooks/paths.py" classify | cut -d' ' -f1 | sort -u)
    if [ -z "$risk" ]; then
      grep -qx -- - <<<"$cls" && { say "task.sh: a target is in no risk class (agents cannot change it): give --risk C and do it yourself, or add it to a class with apply.sh"; exit 2; }
      risk=$(tail -1 <<<"$cls")
    fi
    [[ $risk =~ ^[ABC]$ ]] || { say "task.sh: risk is A, B or C"; exit 2; }
    list=$(printf '%s, ' "${targets[@]}"); body="Target: ${list%, }"$'\n\n'"$body"
    ids=$(api operator GET "/repos/$T/labels?limit=50" | jq -c --arg r "risk:$risk" '[.[] | select(.name == $r or .name == "status:todo") | .id]')
    i=$(jq -nc --arg t "$title" --arg b "$body" --argjson l "$ids" '{title: $t, body: $b, labels: $l}' | api operator POST "/repos/$T/issues" -)
    say "created task #$(jq -r .number <<<"$i") (risk:$risk)"; prompt "$i";;
  prompt) n=${1:?task number}; prompt "$(api operator GET "/repos/$T/issues/$n")";;
  list) api operator GET "/repos/$T/issues?state=open&type=issues&limit=50" | jq -r '.[] | "#\(.number) [\([.labels[].name] | join(", "))] \(.title)"';;
  *) say "usage: task.sh PROJECT_DIR new TITLE --target PATH... [--risk A|B|C] [--body TEXT] | prompt N | list"; exit 2;;
esac
