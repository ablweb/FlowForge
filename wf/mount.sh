#!/bin/bash
# mount.sh PROJECT_DIR OWNER/APP [OWNER/TASKS] [--image IMAGE] [--ci COMMAND] [--fast COMMAND] [--format COMMAND] [--model COMMAND] [--host forgejo|github]: gives an existing git project the
# workflow, files only. Copies the template (template/) into the project: the agents and the pipeline scripts (.claude/agents,
# .claude/hooks), a CLAUDE.md skeleton, and writes .claude/wf.json, the project's own workflow config: its forge repositories (tasks
# default to OWNER/<app>-tasks), its CI (job image, the full check CI runs, the quick check the pipeline runs) and the risk and agent
# classes. The CI comes from the flags, else from the project's toolchain (a `make ci` target, else the marker file of a language pack,
# packs/<name>/detect.py), else from the defaults of wf.yml (`make ci`, `make ci-fast`). The packs also give the architecture model its readers
# (.claude/hooks/readers/): one for each language the project has files in. The core names no language; a pack is the optional part.
# From it come the CI file (once) and the generated .claude/settings.json and CODEOWNERS. Nothing is committed and nothing is overwritten:
# a file that exists stays.
# Then: commit the files, wf/setup.sh PROJECT_DIR (the forge side; --host github: wf/github-setup.sh); later changes go through wf/apply.sh. wf/init.sh does all of it for Forgejo.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=${1:?project directory}; repo=${2:?forge repository, owner/name}; shift 2
tasks=${repo}-tasks; [ $# -gt 0 ] && [[ $1 != --* ]] && { tasks=$1; shift; }
image= full= fast= fmt= host=forgejo; unset model
while [ $# -gt 0 ]; do case $1 in --host) host=$2;; --image) image=$2;; --ci) full=$2;; --fast) fast=$2;; --format) fmt=$2;; --model) model=$2;; *) say "mount.sh: unknown option $1"; exit 2;; esac; shift 2; done
[ -e "$proj/.git" ] || { say "mount.sh: $proj is not a git project"; exit 2; }
case $host in forgejo) cipath=.forgejo/workflows/ci.yml;; github) cipath=.github/workflows/ci.yml;; *) say "mount.sh: --host is forgejo or github"; exit 2;; esac
toolchain() { # DIR: "NAME|FULL|FAST|IMAGE" of the project's toolchain (the first language pack with a marker file in DIR); nothing when it has `make ci` or no pack's marker. The fast check has no install step: the jail has no network
  if [ -f "$1/Makefile" ] && make -C "$1" -n ci >/dev/null 2>&1; then return; fi
  cfg toolchain "$1"
}
components() { # DIR: the CI components of the folders one level down that have a toolchain, as a JSON list; nothing when none has
  local d n name kind rows=
  for d in "$1"/*/; do
    n=$(basename "$d"); case $n in node_modules|vendor|target|dist|build|docs|tests|__pycache__) continue;; esac
    kind=$(toolchain "${d%/}"); [ -n "$kind" ] || continue
    IFS='|' read -r name tfull tfast stack_image <<<"$kind"
    rows+=$(jq -nc --arg n "$(tr -c 'a-z0-9_\n-' - <<<"${n,,}" | tr -d '\n')" --arg p "$n" --arg i "$stack_image" --arg f "$tfull" --arg q "$tfast" \
      '{name: $n, path: $p, image: $i, full: $f, fast: $q}')$'\n'
  done
  [ -z "$rows" ] || jq -sc . <<<"$rows"
}
kind=$(toolchain "$proj"); comps=
[ -n "$kind" ] || [ -n "$image$full$fast" ] || comps=$(components "$proj")
if [ -n "$comps" ]; then
  say "detected CI components, one job each (ci.components of .claude/wf.json; wf/apply.sh changes them):"
  jq -r '.[] | "  \(.name): \(.path)/, image \(.image), CI '"'"'\(.full)'"'"', quick check '"'"'\(.fast)'"'"'"' <<<"$comps" >&2
  say "  the quick check of a component runs in the jail, without network: it must pass in your checkout with no download"
elif [ -n "$kind" ]; then
  IFS='|' read -r name tfull tfast stack_image <<<"$kind"
  [ -n "$image$full$fast" ] || { say "detected the $name toolchain: image $stack_image, CI '$tfull', quick check '$tfast'"
    say "  the quick check runs in the jail, without network: it must pass in your checkout with no download (--image, --ci, --fast or wf/apply.sh change these)"; }
  image=${image:-$stack_image} full=${full:-$tfull} fast=${fast:-$tfast}
fi
image=${image:-$(cfg get ci.image)} full=${full:-$(cfg get ci.full)} fast=${fast:-$(cfg get ci.fast)} model=${model-$(cfg get ci.model)}   # --model "" : no model
[ -n "$fmt" ] || ! [ -f "$proj/scripts/format.py" ] || fmt=$(cfg get ci.format)   # the default formatter only where the project has its script
[[ $repo == */* && $tasks == */* ]] || { say "mount.sh: repositories are owner/name"; exit 2; }
T=$WF_ROOT/template; proj=$(cd "$proj" && pwd)
mkdir -p "$proj/.claude/agents" "$proj/.claude/hooks" "$(dirname "$proj/$cipath")"

put() { # SOURCE DEST: copy unless it exists
  if [ -e "$2" ]; then say "kept (exists): ${2#$proj/}"; else cp -p "$1" "$2"; say "added: ${2#$proj/}"; fi
}
gen() { # DEST CMD...: write the output of CMD unless the file exists; a different existing file is left, the new one beside it
  "${@:2}" >"$1.new"
  if [ ! -e "$1" ]; then mv "$1.new" "$1"; say "added: ${1#$proj/}"
  elif cmp -s "$1" "$1.new"; then rm -f "$1.new"; say "kept (same): ${1#$proj/}"
  else say "kept (exists, differs): ${1#$proj/} (the new one is ${1#$proj/}.new)"; fi
}
ci_file() { cfg ci-file "$proj"; }   # the template's CI file with the project's image and full check; one job per component when it has them
for f in "$T"/.claude/agents/*.md; do put "$f" "$proj/.claude/agents/$(basename "$f")"; done
mkdir -p "$proj/.claude/skills/wf-operator"; put "$T/.claude/skills/wf-operator/SKILL.md" "$proj/.claude/skills/wf-operator/SKILL.md"   # the operator's own: agents do not load skills
for f in "$T"/.claude/hooks/*; do [ -f "$f" ] && put "$f" "$proj/.claude/hooks/$(basename "$f")"; done
for n in $(cfg readers "$proj"); do mkdir -p "$proj/.claude/hooks/readers"; put "$PACKS/$n/reader.py" "$proj/.claude/hooks/readers/$n.py"; done   # the model's readers of the languages the project is written in
put "$T/CLAUDE.md" "$proj/CLAUDE.md"   # a skeleton; the project's own CLAUDE.md stays
[ -e "$proj/.claude/wf.json" ] && say "kept (exists): .claude/wf.json" || { cfg project-config "$repo" "$tasks" "$image" "$full" "$fast" "$fmt" "$model" "$comps" "$host" >"$proj/.claude/wf.json"; say "added: .claude/wf.json"; }
[ -e "$proj/$cipath" ] && say "kept (exists): $cipath" || { ci_file >"$proj/$cipath"; say "added: $cipath"; }
gen "$proj/.claude/settings.json" cfg claude-project "$proj"
gen "$proj/CODEOWNERS" cfg codeowners "$proj"
m=$(jq -r '.ci.model // empty' "$proj/.claude/wf.json")   # the first model, so that two tasks never both add it (that would conflict at the merge)
if [ "$m" = "$(cfg get ci.model)" ] && [ ! -e "$proj/docs/architecture.generated.dsl" ]; then
  (cd "$proj" && sh -c "$m") && [ -e "$proj/docs/architecture.generated.dsl" ] && say "added: docs/architecture.generated.dsl"
fi
for line in ".claude/settings.local.json" ".claude/worktrees/" ".claude/wf/"; do grep -qxF "$line" "$proj/.gitignore" 2>/dev/null || printf '%s\n' "$line" >>"$proj/.gitignore"; done

while IFS=$'\x1f' read -r d c; do   # a make target the project lacks (in the folder where the CI or the pipeline runs it)
  [[ $c =~ ^make\ ([A-Za-z0-9_.-]+)$ ]] && ! make -C "$proj/$d" -n "${BASH_REMATCH[1]}" >/dev/null 2>&1 && say "WARNING: the project has no '$c' in ${d/#./its root} (its CI or the pipeline runs it)"
done < <(jq -r '(.ci.components // [{path: "."}])[] as $u | .ci as $c | ($u.full // $c.full), ($u.fast // $c.fast) | "\($u.path)\u001f\(.)"' "$proj/.claude/wf.json" 2>/dev/null)
say "mounted on $proj for $(jq -r .app "$proj/.claude/wf.json") (files only). Commit them, then $([ "$host" = github ] && echo wf/github-setup.sh || echo wf/setup.sh) $proj puts the project on the forge."
