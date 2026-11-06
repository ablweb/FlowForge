#!/bin/bash
# jail.sh DIR CMD...: runs CMD in DIR inside a bubblewrap jail: read-only filesystem, DIR writable, no network, no home
# directory (so no token and no ~/.ssh), private /tmp. Hooks run outside Claude's sandbox; this is their sandbox.
dir=$1; shift
exec bwrap --ro-bind / / --tmpfs "$HOME" --tmpfs /tmp --bind "$dir" "$dir" --proc /proc --dev /dev --unshare-all \
  --die-with-parent --chdir "$dir" "$@"
