# Shared helpers for the wf scripts (bash). Source it, do not execute it.
# The secret handling, the API and git helpers are the template's (template/.claude/hooks/lib.sh, the pipeline's own copy);
# this adds what only the stack scripts need. The forge address comes from wf.yml here.

WF_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
. "$WF_ROOT/template/.claude/hooks/lib.sh"
cfg() { python3 "$WF_ROOT/wf/cfg.py" "$@"; }
PORT=$(cfg get forgejo.port)
BASE=http://localhost:$PORT
EMAIL_DOMAIN=$(cfg get forgejo.email_domain)
HOOKS=$WF_ROOT/template/.claude/hooks   # the template's pipeline scripts: agent-done.sh, forge, jail.sh (a project runs its own copy)

wait_for() { local n=$1; shift; while [ "$n" -gt 0 ]; do "$@" >/dev/null 2>&1 && return 0; n=$((n - 1)); sleep 1; done; return 1; }
rand_hex() { od -An -N16 -tx1 /dev/urandom | tr -d ' \n'; }
# mounted_copy SRC DEST OWNER/APP OWNER/TASKS: SRC copied to DEST with the template mounted on it, as the forge holds the project
mounted_copy() {
  cp -a "$1/." "$2/" && { [ -e "$2/.git" ] || git -C "$2" init -q -b main; } && "$WF_ROOT/wf/mount.sh" "$2" "$3" "$4" 2>/dev/null
}
