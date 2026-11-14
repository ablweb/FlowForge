#!/bin/bash
# mount.sh PROJECT_DIR OWNER/APP [OWNER/TASKS] [--image IMAGE] [--ci COMMAND] [--fast COMMAND] [--format COMMAND] [--model COMMAND]: gives an existing git project the
# workflow, files only. Copies the template (template/) into the project: the agents and the pipeline scripts (.claude/agents,
# .claude/hooks), a CLAUDE.md skeleton, and writes .claude/wf.json, the project's own workflow config: its forge repositories (tasks
# default to OWNER/<app>-tasks), its CI (job image, the full check CI runs, the quick check the pipeline runs) and the risk and agent
# classes. The CI comes from the flags, else from the project's toolchain (a `make ci` target, else a marker file: package.json,
# go.mod, Cargo.toml, pyproject.toml, setup.py, requirements.txt; images in wf.yml), else from the defaults of wf.yml (`make ci`, `make ci-fast`).
# From it come the CI file (once) and the generated .claude/settings.json and CODEOWNERS. Nothing is committed and nothing is overwritten:
# a file that exists stays.
# Then: commit the files, wf/setup.sh PROJECT_DIR (the forge side); later changes go through wf/apply.sh. wf/init.sh does all of it.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
proj=${1:?project directory}; repo=${2:?forge repository, owner/name}; shift 2
tasks=${repo}-tasks; [ $# -gt 0 ] && [[ $1 != --* ]] && { tasks=$1; shift; }
image= full= fast= fmt=; unset model
while [ $# -gt 0 ]; do case $1 in --image) image=$2;; --ci) full=$2;; --fast) fast=$2;; --format) fmt=$2;; --model) model=$2;; *) say "mount.sh: unknown option $1"; exit 2;; esac; shift 2; done
[ -e "$proj/.git" ] || { say "mount.sh: $proj is not a git project"; exit 2; }
toolchain() { # DIR: "NAME|FULL|FAST" of the project's toolchain; nothing when it has `make ci` or no marker file. The fast check has no install step: the jail has no network
  local d=$1 t install=
  if [ -f "$d/Makefile" ] && make -C "$d" -n ci >/dev/null 2>&1; then return; fi
  if [ -f "$d/package.json" ]; then echo "node|$([ -f "$d/package-lock.json" ] && echo 'npm ci' || echo 'npm install') && npm test|npm test"
  elif [ -f "$d/go.mod" ]; then echo "go|go vet ./... && go test ./...|go test ./..."
  elif [ -f "$d/Cargo.toml" ]; then echo "rust|cargo test|cargo test"
  elif [ -f "$d/pyproject.toml" ] || [ -f "$d/setup.py" ] || [ -f "$d/requirements.txt" ]; then
    if [ -f "$d/requirements.txt" ]; then install="pip install -q -r requirements.txt"; else install="pip install -q -e ."; fi
    if [ -f "$d/pytest.ini" ] || [ -f "$d/conftest.py" ] || grep -qsi pytest "$d"/pyproject.toml "$d"/setup.cfg "$d"/tox.ini "$d"/requirements*.txt; then t="python -m pytest" install+=" && pip install -q pytest"
    else t="python -m unittest discover$([ -d "$d/tests" ] && echo ' -s tests')"; fi
    echo "python|$install && $t|$t"
  fi
}
kind=$(toolchain "$proj")
if [ -n "$kind" ]; then
  IFS='|' read -r name tfull tfast <<<"$kind"; stack_image=$(cfg get "ci.toolchain_images.$name")
  [ -n "$image$full$fast" ] || { say "detected the $name toolchain: image $stack_image, CI '$tfull', quick check '$tfast'"
    say "  the quick check runs in the jail, without network: it must pass in your checkout with no download (--image, --ci, --fast or wf/apply.sh change these)"; }
  image=${image:-$stack_image} full=${full:-$tfull} fast=${fast:-$tfast}
fi
image=${image:-$(cfg get ci.image)} full=${full:-$(cfg get ci.full)} fast=${fast:-$(cfg get ci.fast)} model=${model-$(cfg get ci.model)}   # --model "" : no model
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
[ -e "$proj/.claude/wf.json" ] && say "kept (exists): .claude/wf.json" || { cfg project-config "$repo" "$tasks" "$image" "$full" "$fast" "$fmt" "$model" >"$proj/.claude/wf.json"; say "added: .claude/wf.json"; }
[ -e "$proj/.forgejo/workflows/ci.yml" ] && say "kept (exists): .forgejo/workflows/ci.yml" || { ci_file >"$proj/.forgejo/workflows/ci.yml"; say "added: .forgejo/workflows/ci.yml"; }
gen "$proj/.claude/settings.json" cfg claude-project "$proj"
gen "$proj/CODEOWNERS" cfg codeowners "$proj"
m=$(jq -r '.ci.model // empty' "$proj/.claude/wf.json")   # the first model, so that two tasks never both add it (that would conflict at the merge)
if [ "$m" = "$(cfg get ci.model)" ] && [ ! -e "$proj/docs/architecture.generated.dsl" ]; then
  (cd "$proj" && sh -c "$m") && [ -e "$proj/docs/architecture.generated.dsl" ] && say "added: docs/architecture.generated.dsl"
fi
for line in ".claude/settings.local.json" ".claude/worktrees/" ".claude/wf/"; do grep -qxF "$line" "$proj/.gitignore" 2>/dev/null || printf '%s\n' "$line" >>"$proj/.gitignore"; done

for c in "$(jq -r .ci.full "$proj/.claude/wf.json")" "$(jq -r .ci.fast "$proj/.claude/wf.json")"; do   # a make target the project lacks
  [[ $c =~ ^make\ ([A-Za-z0-9_.-]+)$ ]] && ! make -C "$proj" -n "${BASH_REMATCH[1]}" >/dev/null 2>&1 && say "WARNING: the project has no '$c' (its CI or the pipeline runs it)"
done
say "mounted on $proj for $(jq -r .app "$proj/.claude/wf.json") (files only). Commit them, then wf/setup.sh $proj puts the project on the forge."
