#!/bin/bash
# mount.sh PROJECT_DIR OWNER/REPO [OWNER/TASKS-REPO]: gives an existing git project the workflow.
# Copies the template into the project (agents, project settings, CODEOWNERS, CI file, CLAUDE.md), and writes what is specific to
# this machine into the project's uncommitted .claude/settings.local.json: WF_HOME (this package, where the hook and the forge
# tool live) and the forge repository names. Nothing is committed and nothing is overwritten: a file that exists stays.
# The project must offer `make ci` and `make ci-fast`. This only changes files on this machine: the project still has to exist as a
# repository on the forge with the workflow's protection rules (not automated yet; see docs/COMPONENTS.md, `mount.sh`).
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=${1:?project directory}; repo=${2:?forge repository, owner/name}; tasks=${3:-operator/sample-tasks}
[ -e "$proj/.git" ] || { say "mount.sh: $proj is not a git project"; exit 2; }
[[ $repo == */* ]] || { say "mount.sh: the repository is owner/name"; exit 2; }
T=$WF_ROOT/sample-app; proj=$(cd "$proj" && pwd)
mkdir -p "$proj/.claude/agents" "$proj/.forgejo/workflows"

put() { # SOURCE DEST: copy unless it exists
  if [ -e "$2" ]; then say "kept (exists): ${2#$proj/}"; else cp "$1" "$2"; say "added: ${2#$proj/}"; fi
}
for f in "$T"/.claude/agents/*.md; do put "$f" "$proj/.claude/agents/$(basename "$f")"; done
cfg claude-project >"$proj/.claude/settings.json.new" && if [ -e "$proj/.claude/settings.json" ] && ! cmp -s "$proj/.claude/settings.json" "$proj/.claude/settings.json.new"; then
  say "kept (exists, differs): .claude/settings.json (the new one is .claude/settings.json.new)"; else mv "$proj/.claude/settings.json.new" "$proj/.claude/settings.json"; say "added: .claude/settings.json"; fi
cfg codeowners >"$proj/CODEOWNERS.new"; if [ -e "$proj/CODEOWNERS" ]; then rm -f "$proj/CODEOWNERS.new"; say "kept (exists): CODEOWNERS"; else mv "$proj/CODEOWNERS.new" "$proj/CODEOWNERS"; say "added: CODEOWNERS"; fi
put "$T/CLAUDE.md" "$proj/CLAUDE.md"
put "$T/.forgejo/workflows/ci.yml" "$proj/.forgejo/workflows/ci.yml"

# what is specific to this machine and operator: not committed
jq -n --arg h "$WF_ROOT" --arg a "$repo" --arg t "$tasks" '{env: {WF_HOME: $h, FORGE_APP: $a, FORGE_TASKS: $t}}' >"$proj/.claude/settings.local.json"; say "written: .claude/settings.local.json (WF_HOME, FORGE_APP, FORGE_TASKS)"
for line in ".claude/settings.local.json" ".claude/worktrees/" ".claude/wf/"; do grep -qxF "$line" "$proj/.gitignore" 2>/dev/null || printf '%s\n' "$line" >>"$proj/.gitignore"; done

for tgt in ci ci-fast; do make -C "$proj" -n "$tgt" >/dev/null 2>&1 || say "WARNING: the project has no 'make $tgt' (the workflow needs it)"; done
say "mounted on $proj for $repo (files only). The forge side is not automated yet: the project must exist as $repo on the forge with the protection rules."
