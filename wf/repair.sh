#!/bin/bash
# repair.sh PROJECT_DIR [--check]: puts the wf files of a mounted project back to this package's, in the project's checkout, and nothing else. install.sh keeps whatever exists, so a
# fix of a template file (the pipeline hook, the forge tool, the agents) never reaches a project by itself and a broken file stays broken; repair.sh replaces them, by default.
# It replaces each template file of this package (for the project's host, and for the agents when the project has them and the package holds them) that is missing or differs (a file
# edited by hand is overwritten), the model readers (.claude/hooks/readers/, from packs/) of the languages of the project, and renders settings.json and CODEOWNERS again from
# .claude/wf.json. It lands nothing and starts no pipeline: the repair of the infrastructure does not run on the infrastructure. The files are the project's to commit (class C: wf/land.sh).
#   --check    changes nothing: lists each file as missing or differing and exits 1 when something is out of date
# Not touched: CLAUDE.md, the CI file and .claude/wf.json (the project's own after the install).
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=$(cd "${1:?project directory}" && pwd); shift
check=; for a in "$@"; do case $a in --check) check=1;; *) say "repair.sh: unknown option $a (repair.sh PROJECT_DIR [--check])"; exit 2;; esac; done
[ -f "$proj/.claude/wf.json" ] || { say "repair.sh: $proj is not mounted (run install.sh first)"; exit 2; }
T=$WF_ROOT/template; stale=(); host=$(jq -r '.forge.host // "forgejo"' "$proj/.claude/wf.json")
pkg=$(cfg package-profile); [ "$(jq -r '.profile // "agents"' "$proj/.claude/wf.json")" != ci ] || pkg=ci   # a ci project is repaired with the files of ci, whatever the package
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
while IFS= read -r f; do   # the template files of the package and the host (wf/layers.json), except the skeleton CLAUDE.md that the project makes its own
  [ "$f" != CLAUDE.md ] || continue
  if [ ! -e "$proj/$f" ]; then say "missing: $f"; stale+=("$f")
  elif ! cmp -s "$T/$f" "$proj/$f"; then say "differs: $f ($(diff "$T/$f" "$proj/$f" | grep -c '^[<>]') lines)"; stale+=("$f"); fi
done < <(cfg template-files "$pkg" "$host")
for n in $([ "$pkg" != ci ] && cfg readers "$proj"); do   # the model's readers of the languages of the project (packs/<name>/reader.py)
  f=.claude/hooks/readers/$n.py
  if [ ! -e "$proj/$f" ]; then say "missing: $f"; stale+=("$f")
  elif ! cmp -s "$PACKS/$n/reader.py" "$proj/$f"; then say "differs: $f"; stale+=("$f"); fi
done
for g in $([ "$pkg" != ci ] && echo .claude/settings.json) CODEOWNERS; do   # the files rendered from .claude/wf.json
  case $g in CODEOWNERS) cfg codeowners "$proj" >"$tmp/gen";; *) cfg claude-project "$proj" >"$tmp/gen";; esac
  if [ ! -e "$proj/$g" ]; then say "missing: $g"; stale+=("$g")
  elif ! cmp -s "$tmp/gen" "$proj/$g"; then say "differs: $g"; stale+=("$g"); fi
done
[ ${#stale[@]} -gt 0 ] || { say "repair.sh: the wf files are as the package has them"; exit 0; }
[ -z "$check" ] || { say "repair.sh: ${#stale[@]} file(s) out of date; run without --check to replace them"; exit 1; }
for f in "${stale[@]}"; do
  mkdir -p "$proj/$(dirname "$f")"
  case $f in
    .claude/hooks/readers/*) cp -p "$PACKS/$(basename "$f" .py)/reader.py" "$proj/$f";;
    CODEOWNERS) cfg codeowners "$proj" >"$proj/$f";;
    .claude/settings.json) cfg claude-project "$proj" >"$proj/$f";;
    *) cp -p "$T/$f" "$proj/$f";;
  esac
done
say "repair.sh: replaced ${#stale[@]} file(s) in $proj; nothing is committed or landed (commit them, or wf/land.sh -C $proj \"message\" PATH...)"
