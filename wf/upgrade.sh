#!/bin/bash
# upgrade.sh PROJECT_DIR [--apply] [--local]: brings the template files of a mounted project up to date. mount.sh keeps whatever
# exists, so a fix of a template file (the pipeline hook, the forge tool, the agents) never reaches a project by itself.
#   without --apply   reports each template file as missing or differing; exits 1 when something is out of date
#   --apply           replaces those files by the template's (a file you changed yourself is overwritten: read the report first),
#                     renders settings.json and CODEOWNERS again and lands everything (apply.sh: class C, so PR, CI, force-merge)
#   --local           with --apply: replace and render only, land nothing
# The model readers (.claude/hooks/readers/, from packs/) of the languages of the project are brought up to date too.
# Not touched: CLAUDE.md, the CI file and .claude/wf.json (the project's own after the mount).
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); shift
apply= local_=; for a in "$@"; do case $a in --apply) apply=1;; --local) local_=--local;; *) say "upgrade.sh: unknown option $a"; exit 2;; esac; done
[ -f "$proj/.claude/wf.json" ] || { say "upgrade.sh: $proj is not mounted (run wf/mount.sh first)"; exit 2; }
T=$WF_ROOT/template; stale=(); profile=$(jq -r '.profile // "agents"' "$proj/.claude/wf.json"); host=$(jq -r '.forge.host // "forgejo"' "$proj/.claude/wf.json")
while IFS= read -r f; do   # the template files of the project's profile and host (wf/layers.json), except the skeleton CLAUDE.md that the project makes its own
  [ "$f" != CLAUDE.md ] || continue
  if [ ! -e "$proj/$f" ]; then say "missing: $f"; stale+=("$f")
  elif ! cmp -s "$T/$f" "$proj/$f"; then say "differs: $f ($(diff "$T/$f" "$proj/$f" | grep -c '^[<>]') lines)"; stale+=("$f"); fi
done < <(cfg template-files "$profile" "$host")
for n in $([ "$profile" = agents ] && cfg readers "$proj"); do   # the model's readers of the languages of the project (packs/<name>/reader.py)
  f=.claude/hooks/readers/$n.py
  if [ ! -e "$proj/$f" ]; then say "missing: $f"; stale+=("$f")
  elif ! cmp -s "$PACKS/$n/reader.py" "$proj/$f"; then say "differs: $f"; stale+=("$f"); fi
done
[ ${#stale[@]} -gt 0 ] || { say "upgrade.sh: the template files are up to date"; exit 0; }
[ -n "$apply" ] || { say "upgrade.sh: ${#stale[@]} file(s) out of date; run again with --apply"; exit 1; }
args=(); for f in "${stale[@]}"; do
  src=$T/$f; case $f in .claude/hooks/readers/*) src=$PACKS/$(basename "$f" .py)/reader.py;; esac
  mkdir -p "$proj/$(dirname "$f")"; cp -p "$src" "$proj/$f"; args+=(--file "$f"); done
exec "$WF_ROOT/wf/apply.sh" "$proj" ${local_:+"$local_"} "${args[@]}"
