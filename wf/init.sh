#!/bin/bash
# init.sh PROJECT_DIR [OWNER/APP] [mount options]: the whole setup of a project in one command. Checks the tools it needs, builds the job
# image and brings up the stack and the accounts when they are missing, mounts the workflow (mount.sh, its options pass through), commits the
# mounted files (only them) and puts the project on the forge (setup.sh). OWNER/APP defaults to operator/<folder name>. Safe to rerun.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
[ -d "${1:-}" ] || { say "usage: init.sh PROJECT_DIR [OWNER/APP] [--image IMAGE] [--ci COMMAND] [--fast COMMAND] [--format COMMAND] [--model COMMAND]"; exit 2; }
proj=$(cd "$1" && pwd); shift
repo=; if [ $# -gt 0 ] && [[ $1 != --* ]]; then repo=$1; shift; fi
[ -n "$repo" ] || repo=$(basename "$proj" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9._\n-' '-')
[[ $repo == */* ]] || repo=$(cfg get repos.app.owner)/$repo
[ -e "$proj/.git" ] || { say "init.sh: $proj is not a git project (git init, and commit what is there)"; exit 2; }

missing=$(for t in podman git jq curl python3 bwrap; do command -v "$t" >/dev/null || printf '%s ' "$t"; done)
[ -z "$missing" ] || { say "init.sh: missing tools: $missing"; exit 2; }
command -v claude >/dev/null || say "note: no claude binary on PATH (the operator session runs in the Claude Code app; the pipeline starts the reviewer with claude)"

"$WF_ROOT/wf/mount.sh" "$proj" "$repo" "$@"
image=$(jq -r .ci.image "$proj/.claude/wf.json")
if [ "$image" = "$(cfg get forgejo.job_image)" ] && ! podman image exists "$image"; then say "building the job image $image"; podman build -q -t "$image" -f "$WF_ROOT/Containerfile.wf-tools" "$WF_ROOT" >/dev/null; fi
curl -fsS "$BASE/api/healthz" >/dev/null 2>&1 || { say "bringing up the stack"; "$WF_ROOT/wf/forgejo.sh" up; }
[ -f "$STATE/operator.env" ] || { say "creating the accounts"; "$WF_ROOT/wf/bootstrap.sh"; }

git -C "$proj" add -- .claude CLAUDE.md CODEOWNERS .forgejo .gitignore   # the mounted files only: the user's other changes stay theirs
[ ! -e "$proj/docs/architecture.generated.dsl" ] || git -C "$proj" add -- docs/architecture.generated.dsl   # (the first architecture model)
if ! git -C "$proj" diff --cached --quiet; then git -C "$proj" commit -q -m "chore: mount the workflow"; say "committed the mounted files"; fi
"$WF_ROOT/wf/setup.sh" "$proj"
