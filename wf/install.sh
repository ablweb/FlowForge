#!/bin/bash
# install.sh PROJECT OWNER/APP [OWNER/TASKS] --host github|forgejo [--profile ci|agents] [mount.sh options]: installs the workflow of this package on a git project: it checks what the
# tools need, then runs mount.sh (files only; nothing is committed). The package is the folder this file is in (the tools stay here, the template files go to the project).
# --profile defaults to agents when the package has it, else ci; a package refuses a profile it does not hold (the file PACKAGE says which it holds).
set -euo pipefail
here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd); root=$here; [ -d "$root/wf" ] || root=$(dirname "$here")
say() { printf '%s\n' "$*" >&2; }
[ $# -ge 2 ] || { sed -n '2,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
host= profile= args=()
while [ $# -gt 0 ]; do case $1 in --host) host=${2:-}; shift 2;; --profile) profile=${2:-}; shift 2;; *) args+=("$1"); shift;; esac; done
case $host in github|forgejo) ;; *) say "install.sh: --host github or forgejo"; exit 2;; esac
profiles="ci agents"; pkg="this checkout"
if [ -f "$root/PACKAGE" ]; then profiles=$(sed -n 's/^profiles=//p' "$root/PACKAGE"); pkg=wf-$(sed -n 's/^package=//p' "$root/PACKAGE"); fi
[ -n "$profile" ] || case " $profiles " in *" agents "*) profile=agents;; *) profile=ci;; esac
case " $profiles " in *" $profile "*) ;; *) say "install.sh: $pkg holds the profile(s) $profiles, not $profile (the agents are in wf-agents)"; exit 2;; esac
missing=$(for t in git jq curl python3; do command -v "$t" >/dev/null || printf '%s ' "$t"; done)
python3 -c 'import yaml' 2>/dev/null || missing+="python3-yaml "
[ "$profile" != agents ] || command -v bwrap >/dev/null || missing+="bwrap (bubblewrap: the jail of the quick check) "
[ -z "$missing" ] || { say "install.sh: missing: $missing"; exit 2; }
exec "$root/wf/mount.sh" "${args[@]}" --host "$host" --profile "$profile"
