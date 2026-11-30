#!/bin/bash
# install.sh PROJECT OWNER/APP [OWNER/TASKS] --host github|forgejo [mount.sh options]: installs the workflow of this package on a git project, conservatively: it checks what the
# tools need, then runs mount.sh (files only; nothing is committed, nothing that exists is overwritten). The package is the folder this file is in (the tools stay here, the template
# files go to the project) and it decides what is installed: wf-ci the CI and the risk rules, wf-agents the agents too, wf-full the agents and the ponytail role. An option it does not know is refused by mount.sh, which names what the package takes.
# To replace a file that is broken or out of date, run wf/repair.sh.
set -euo pipefail
here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd); root=$here; [ -d "$root/wf" ] || root=$(dirname "$here")
say() { printf '%s\n' "$*" >&2; }
[ $# -ge 2 ] || { sed -n '2,3p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
host= args=()
while [ $# -gt 0 ]; do case $1 in --host) host=${2:-}; shift 2;; *) args+=("$1"); shift;; esac; done
case $host in github|forgejo) ;; *) say "install.sh: --host github or forgejo"; exit 2;; esac
package=full; [ ! -f "$root/PACKAGE" ] || package=$(sed -n 's/^package=//p' "$root/PACKAGE")
missing=$(for t in git jq curl python3; do command -v "$t" >/dev/null || printf '%s ' "$t"; done)
python3 -c 'import yaml' 2>/dev/null || missing+="python3-yaml "
[ "$package" = ci ] || command -v bwrap >/dev/null || missing+="bwrap (bubblewrap: the jail of the quick check) "
[ -z "$missing" ] || { say "install.sh: missing: $missing"; exit 2; }
exec "$root/wf/mount.sh" "${args[@]}" --host "$host"
