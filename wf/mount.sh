#!/bin/bash
# mount.sh PROJECT_DIR OWNER/APP [OWNER/TASKS] [--image IMAGE] [--ci COMMAND] [--fast COMMAND] [--format COMMAND]: gives an existing git project the
# workflow, files only. Copies the template (template/) into the project: the agents and the pipeline scripts (.claude/agents,
# .claude/hooks), a CLAUDE.md skeleton, and writes .claude/wf.json, the project's own workflow config: its forge repositories (tasks
# default to OWNER/<app>-tasks), its CI (job image, the full check CI runs, the quick check the pipeline runs; defaults from wf.yml,
# `make ci` and `make ci-fast`), and the risk and agent classes. From it come the CI file (once) and the generated
# .claude/settings.json and CODEOWNERS. Nothing is committed and nothing is overwritten: a file that exists stays.
# Then: commit the files, wf/setup.sh PROJECT_DIR (the forge side); later changes go through wf/apply.sh.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=${1:?project directory}; repo=${2:?forge repository, owner/name}; shift 2
tasks=${repo}-tasks; [ $# -gt 0 ] && [[ $1 != --* ]] && { tasks=$1; shift; }
image=$(cfg get ci.image) full=$(cfg get ci.full) fast=$(cfg get ci.fast) fmt=
while [ $# -gt 0 ]; do case $1 in --image) image=$2;; --ci) full=$2;; --fast) fast=$2;; --format) fmt=$2;; *) say "mount.sh: unknown option $1"; exit 2;; esac; shift 2; done
[ -e "$proj/.git" ] || { say "mount.sh: $proj is not a git project"; exit 2; }
[ -n "$fmt" ] || ! [ -f "$proj/scripts/format.py" ] || fmt=$(cfg get ci.format)   # the default formatter only where the project has its script
[[ $repo == */* && $tasks == */* ]] || { say "mount.sh: repositories are owner/name"; exit 2; }
T=$WF_ROOT/template; proj=$(cd "$proj" && pwd)
mkdir -p "$proj/.claude/agents" "$proj/.claude/hooks" "$proj/.forgejo/workflows"

put() { # SOURCE DEST: copy unless it exists
  if [ -e "$2" ]; then say "kept (exists): ${2#$proj/}"; else cp -p "$1" "$2"; say "added: ${2#$proj/}"; fi
}
gen() { # DEST CMD...: write the output of CMD unless the file exists; a different existing file is left, the new one beside it
  "${@:2}" >"$1.new"
  if [ ! -e "$1" ]; then mv "$1.new" "$1"; say "added: ${1#$proj/}"
  elif cmp -s "$1" "$1.new"; then rm -f "$1.new"; say "kept (same): ${1#$proj/}"
  else say "kept (exists, differs): ${1#$proj/} (the new one is ${1#$proj/}.new)"; fi
}
ci_file() { # the template's CI file with the project's image and full check
  jq -nj --arg i "$(jq -r .ci.image "$proj/.claude/wf.json")" --arg c "$(jq -r .ci.full "$proj/.claude/wf.json")" --rawfile t "$T/.forgejo/workflows/ci.yml" \
    '$t | sub("@IMAGE@"; $i) | sub("@CI@"; $c)'
}
for f in "$T"/.claude/agents/*.md; do put "$f" "$proj/.claude/agents/$(basename "$f")"; done
mkdir -p "$proj/.claude/skills/wf-operator"; put "$T/.claude/skills/wf-operator/SKILL.md" "$proj/.claude/skills/wf-operator/SKILL.md"   # the operator's own: agents do not load skills
for f in "$T"/.claude/hooks/*; do [ -f "$f" ] && put "$f" "$proj/.claude/hooks/$(basename "$f")"; done
put "$T/CLAUDE.md" "$proj/CLAUDE.md"   # a skeleton; the project's own CLAUDE.md stays
[ -e "$proj/.claude/wf.json" ] && say "kept (exists): .claude/wf.json" || { cfg project-config "$repo" "$tasks" "$image" "$full" "$fast" "$fmt" >"$proj/.claude/wf.json"; say "added: .claude/wf.json"; }
[ -e "$proj/.forgejo/workflows/ci.yml" ] && say "kept (exists): .forgejo/workflows/ci.yml" || { ci_file >"$proj/.forgejo/workflows/ci.yml"; say "added: .forgejo/workflows/ci.yml"; }
gen "$proj/.claude/settings.json" cfg claude-project "$proj"
gen "$proj/CODEOWNERS" cfg codeowners "$proj"
for line in ".claude/settings.local.json" ".claude/worktrees/" ".claude/wf/"; do grep -qxF "$line" "$proj/.gitignore" 2>/dev/null || printf '%s\n' "$line" >>"$proj/.gitignore"; done

for c in "$(jq -r .ci.full "$proj/.claude/wf.json")" "$(jq -r .ci.fast "$proj/.claude/wf.json")"; do   # a make target the project lacks
  [[ $c =~ ^make\ ([A-Za-z0-9_.-]+)$ ]] && ! make -C "$proj" -n "${BASH_REMATCH[1]}" >/dev/null 2>&1 && say "WARNING: the project has no '$c' (its CI or the pipeline runs it)"
done
say "mounted on $proj for $(jq -r .app "$proj/.claude/wf.json") (files only). Commit them, then wf/setup.sh $proj puts the project on the forge."
