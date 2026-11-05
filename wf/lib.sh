# Shared helpers for the wf scripts (bash). Source it, do not execute it.
# Secrets live in .wf/run (mode 700): <user>.env holds the password and token, <user>.hdr the auth header
# that curl reads with -H @file, so no token ever appears on a command line or in output.

umask 077
WF_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
STATE=$WF_ROOT/.wf/run
mkdir -p "$STATE" && chmod 700 "$WF_ROOT/.wf" "$STATE"

cfg() { python3 "$WF_ROOT/wf/cfg.py" "$@"; }
PORT=$(cfg get forgejo.port)
BASE=http://localhost:$PORT
EMAIL_DOMAIN=$(cfg get forgejo.email_domain)
BODY=${BODY:-$STATE/.body.$$}
trap 'rm -f "$BODY"' EXIT

say() { printf '%s\n' "$*" >&2; }
wait_for() { local n=$1; shift; while [ "$n" -gt 0 ]; do "$@" >/dev/null 2>&1 && return 0; n=$((n - 1)); sleep 1; done; return 1; }
hdr() { printf '%s/%s.hdr' "$STATE" "$1"; }

# api_raw USER METHOD PATH [JSON|-]: prints the HTTP status, body goes to $BODY. "-" reads the JSON from stdin.
api_raw() {
  local user=$1 method=$2 path=$3 data=${4:-}
  local args=(-sS -o "$BODY" -w '%{http_code}' -X "$method" -H "@$(hdr "$user")")
  if [ "$data" = "-" ]; then args+=(-H 'Content-Type: application/json' --data-binary @-)
  elif [ -n "$data" ]; then args+=(-H 'Content-Type: application/json' -d "$data"); fi
  curl "${args[@]}" "$BASE/api/v1$path" || echo 000
}

# api USER METHOD PATH [JSON|-]: body on stdout, non-zero on a non-2xx status.
api() {
  local code; code=$(api_raw "$@")
  if [ "${code:0:1}" != 2 ]; then say "api $2 $3 as $1 -> $code: $(head -c 300 "$BODY" 2>/dev/null)"; return 1; fi
  cat "$BODY"
}

# Git over HTTP as USER; the token travels in the environment, not in argv.
git_as() {
  local user=$1; shift
  GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=http.extraHeader GIT_CONFIG_VALUE_0="$(cat "$(hdr "$user")")" \
    GIT_CONFIG_KEY_1=credential.helper GIT_CONFIG_VALUE_1= \
    GIT_TERMINAL_PROMPT=0 git "$@"
}

rand_hex() { od -An -N16 -tx1 /dev/urandom | tr -d ' \n'; }
