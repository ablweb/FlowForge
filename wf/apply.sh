#!/bin/bash
# apply.sh PROJECT_DIR [JQ-FILTER] [--local] [--file PATH]...: changes a project's workflow rules and puts them in force. This is the one way the
# restrictions change (the files are class C, so the agents cannot touch them; the operator runs this, the user approves).
#   JQ-FILTER   edits .claude/wf.json, e.g. '.risk.B.paths += ["lib/**"]' or '.agents.classes = ["B"]'; checked before it is kept
#   --file PATH also lands that file (upgrade.sh uses it for the template files it replaced); repeatable
# Then .claude/settings.json and CODEOWNERS are rendered from .claude/wf.json; unless --local, the changed files are landed on the
# forge's main (land.sh: PR, green CI, force-merge by operator), the forge's protected files are set to the project's class C, and
# the checkout is brought to the new main.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); shift; c=$proj/.claude/wf.json
filter=; local_only=; extra=()
while [ $# -gt 0 ]; do case $1 in --local) local_only=1;; --file) extra+=("${2:?--file needs a path}"); shift;; *) filter=$1;; esac; shift; done
[ -f "$c" ] || { say "apply.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
if [ -n "$filter" ]; then
  cp "$c" "$c.old"; jq "$filter" "$c.old" >"$c" || { mv "$c.old" "$c"; say "apply.sh: the filter failed"; exit 2; }
  cfg check "$proj" >&2 || { mv "$c.old" "$c"; say "apply.sh: refused, .claude/wf.json unchanged"; exit 2; }
  rm -f "$c.old"
fi
files=(.claude/wf.json CODEOWNERS "${extra[@]}")
if [ "$(jq -r '.profile // "agents"' "$c")" = agents ]; then cfg claude-project "$proj" >"$proj/.claude/settings.json"; files+=(.claude/settings.json); fi   # (the ci profile has no agents: no settings)
cfg codeowners "$proj" >"$proj/CODEOWNERS"
changed=$(git -C "$proj" status --porcelain -- "${files[@]}" | cut -c4- | tr '\n' ' ')
[ -n "$local_only" ] && { say "rendered${changed:+, changed: $changed}"; exit 0; }
app=$(jq -r .app "$c")
if [ -n "$changed" ]; then
  "$WF_ROOT/wf/land.sh" -C "$proj" "chore: workflow rules${filter:+: $filter}" "${files[@]}"
  for f in "${files[@]}"; do   # the checkout follows main: what was landed comes back with the pull (a new file is removed first)
    if git -C "$proj" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then git -C "$proj" checkout -q -- "$f"; else rm -f "$proj/$f"; fi
  done
  if [ "$(git -C "$proj" symbolic-ref --short HEAD 2>/dev/null)" = main ]; then "$proj/.claude/hooks/forge" operator git -C "$proj" pull -q --ff-only "$("$proj/.claude/hooks/forge" operator repo-url)" main
  else say "apply.sh: the checkout is not on main; pull main yourself"; fi
else say "apply.sh: nothing changed to land"; fi
"$proj/.claude/hooks/forge" operator protect-files "$(cfg protected "$proj")" || { say "apply.sh: the protected files of $app are not set"; exit 1; }
say "applied to $app: protected files $(cfg protected "$proj")"
