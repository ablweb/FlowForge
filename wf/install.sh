#!/bin/bash
# install.sh PROJECT OWNER/APP [OWNER/TASKS] --host github|forgejo [options]: the one entry of a package. The project is on the forge already with a main (GitHub: the user's repository; Forgejo: wf/forgejo.sh
# repo makes it empty, the user pushes the project). It checks what the tools need, mounts the workflow on the git project (files only; nothing that exists is overwritten) and does the forge side
# (wf/github-setup.sh or wf/setup.sh): credentials and repositories checked, tasks repository, settings, labels and the rules of main. It adds, commits and pushes nothing, and prints the wf/land.sh
# command that lands the mounted files through a pull request. Safe to rerun. The package is the folder this file is in and decides what is installed: wf-ci the CI and the risk rules, wf-agents
# the agents too, wf-full the agents and the ponytail role. A file that is broken or out of date is replaced by wf/repair.sh.
set -euo pipefail
here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd); root=$here; [ -d "$root/wf" ] || root=$(dirname "$here")
say() { printf '%s\n' "$*" >&2; }
[ $# -ge 2 ] || { sed -n '2,3p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
host= args=()
while [ $# -gt 0 ]; do case $1 in --host) host=${2:-}; shift 2;; *) args+=("$1"); shift;; esac; done
case $host in github) setup=github-setup.sh;; forgejo) setup=setup.sh;; *) say "install.sh: --host github or forgejo"; exit 2;; esac
package=full; [ ! -f "$root/PACKAGE" ] || package=$(sed -n 's/^package=//p' "$root/PACKAGE")
missing=$(for t in git jq curl python3; do command -v "$t" >/dev/null || printf '%s ' "$t"; done)
python3 -c 'import yaml' 2>/dev/null || missing+="python3-yaml "
[ "$package" = ci ] || command -v bwrap >/dev/null || missing+="bwrap (bubblewrap: the jail of the quick check) "
[ "$host" != forgejo ] || command -v podman >/dev/null || missing+="podman (the local Forgejo) "
[ -z "$missing" ] || { say "install.sh: missing: $missing"; exit 2; }
"$root/wf/mount.sh" "${args[@]}" --host "$host"
"$root/wf/$setup" "${args[0]}"
