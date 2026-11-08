#!/bin/bash
# mount.sh PROJECT_DIR OWNER/REPO [OWNER/TASKS-REPO]: gives an existing git project the workflow.
# Copies the whole template (template/) into the project: agents and the pipeline scripts (.claude/agents, .claude/hooks), the project
# settings, CODEOWNERS, the CI file, CLAUDE.md, and .claude/hooks/wf.json (forge address and repository names). The project then
# holds everything it runs; secrets stay in the per-user state folder. Nothing is committed and nothing is overwritten: a file that
# exists stays. The project must offer `make ci` and `make ci-fast`. This only changes files on this machine: the project still has
# to exist as a repository on the forge with the workflow's protection rules (not automated yet; see docs/COMPONENTS.md, `mount.sh`).
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=${1:?project directory}; repo=${2:?forge repository, owner/name}; tasks=${3:-operator/sample-tasks}
[ -e "$proj/.git" ] || { say "mount.sh: $proj is not a git project"; exit 2; }
[[ $repo == */* ]] || { say "mount.sh: the repository is owner/name"; exit 2; }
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
for f in "$T"/.claude/agents/*.md; do put "$f" "$proj/.claude/agents/$(basename "$f")"; done
for f in agent-done.sh forge jail.sh lib.sh paths.py; do put "$T/.claude/hooks/$f" "$proj/.claude/hooks/$f"; done
put "$T/CLAUDE.md" "$proj/CLAUDE.md"   # a skeleton; the project's own CLAUDE.md stays
put "$T/.forgejo/workflows/ci.yml" "$proj/.forgejo/workflows/ci.yml"
gen "$proj/.claude/hooks/wf.json" cfg hooks-config "$repo" "$tasks"
gen "$proj/.claude/settings.json" cfg claude-project "$proj"
gen "$proj/CODEOWNERS" cfg codeowners
for line in ".claude/settings.local.json" ".claude/worktrees/" ".claude/wf/"; do grep -qxF "$line" "$proj/.gitignore" 2>/dev/null || printf '%s\n' "$line" >>"$proj/.gitignore"; done

for tgt in ci ci-fast; do make -C "$proj" -n "$tgt" >/dev/null 2>&1 || say "WARNING: the project has no 'make $tgt' (the workflow needs it)"; done
say "mounted on $proj for $repo (files only). The forge side is not automated yet: the project must exist as $repo on the forge with the protection rules."
