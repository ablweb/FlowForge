# Shared helpers for the wf scripts (bash). Source it, do not execute it.
# The secret handling, the API and git helpers are the template's (template/.claude/hooks/lib.sh, the pipeline's own copy);
# this adds what only the stack scripts need. The forge address comes from host-forgejo.yml here.

WF_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$WF_ROOT/template/.claude/hooks/lib.sh"
cfg() { python3 "$WF_ROOT/wf/cfg.py" "$@"; }
PORT=$(cfg get forgejo.port 2>/dev/null || true)   # the lab's stack (wf/lab.yml); a package has none and takes the address from the project
BASE=${PORT:+http://localhost:$PORT}; export WF_FORGE_BASE=${WF_FORGE_BASE-$BASE}
EMAIL_DOMAIN=$(cfg get forgejo.email_domain)
HOOKS=$WF_ROOT/template/.claude/hooks   # the template's pipeline scripts: agent-done.sh, forge, jail.sh (a project runs its own copy)
PACKS=${WF_PACKS:-$WF_ROOT/packs}   # the language packs, the optional part (cfg.py reads the same variable)

wait_for() { local n=$1; shift; while [ "$n" -gt 0 ]; do "$@" >/dev/null 2>&1 && return 0; n=$((n - 1)); sleep 1; done; return 1; }
rand_hex() { od -An -N16 -tx1 /dev/urandom | tr -d ' \n'; }
# forge_checkout DIR OWNER/APP: makes DIR an operator checkout of the forge repository. Claude Code cuts every agent worktree from
# origin's main after a `git fetch origin` (local HEAD only when the fetch fails), so origin must be the forge and fetchable: a
# credential helper reads the operator's token from the state folder at fetch time (no token in the project or its .git/config).
forge_checkout() {
  local url=$BASE/$2.git cur; cur=$(git -C "$1" remote get-url origin 2>/dev/null) || { git -C "$1" remote add origin "$url"; cur=$url; }
  [ "$cur" = "$url" ] || say "WARNING: origin of $1 is $cur, not the forge ($url): Claude Code cuts agent worktrees from origin's main"
  git -C "$1" config "credential.$BASE.helper" "!f() { echo username=operator; echo password=\$(sed 's/^Authorization: token //' '$(hdr operator)'); }; f"
}
# mounted_copy SRC DEST OWNER/APP OWNER/TASKS: SRC copied to DEST with the template mounted on it, as the forge holds the project
mounted_copy() {
  cp -a "$1/." "$2/" && { [ -e "$2/.git" ] || git -C "$2" init -q -b main; } && "$WF_ROOT/wf/mount.sh" "$2" "$3" "$4" 2>/dev/null &&
    { [ -z "${WF_MOUNT_FILTER:-}" ] || "$WF_ROOT/wf/apply.sh" "$2" "$WF_MOUNT_FILTER" --local >/dev/null 2>&1; }   # a jq filter on the project's rules: the checks use it to give class B a standing approver
}

# land_command PROJECT_DIR: the wf/land.sh command that lands the files install.sh mounted (class C, so main takes them through a pull request)
land_command() { local f l=; for f in .claude CLAUDE.md CODEOWNERS .github .forgejo .gitignore docs/architecture.generated.dsl; do [ ! -e "$1/$f" ] || l+=" $f"; done; printf '%s/wf/land.sh -C %s "chore: mount the workflow"%s' "$WF_ROOT" "$1" "$l"; }
