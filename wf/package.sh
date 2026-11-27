#!/bin/bash
# package.sh [--version V] [--out DIR] [PACKAGE...]: builds the packages (default all of wf/layers.json: ci, agents, full) as DIR/wf-<package>-<version>.tar.gz (DIR default dist/),
# and DIR/SHA256SUMS. A package is the files of its layers (wf/layers.json: the template files go under template/, the tools where they are in this repository) and, at its root,
# install.sh (a copy of wf/install.sh) and PACKAGE (package, version, layers, the profiles it holds). The archives are reproducible: the same commit gives the same bytes.
# Version: --version, else the file VERSION of this repository (the number of the release; `-dirty` is added when the working tree differs from the commit). usage after unpacking: ./install.sh PROJECT OWNER/APP --host github|forgejo [--profile ci|agents]
set -euo pipefail
root=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd); cd "$root"
say() { printf '%s\n' "$*" >&2; }
version= out=dist pkgs=()
while [ $# -gt 0 ]; do case $1 in --version) version=${2:?}; shift 2;; --out) out=${2:?}; shift 2;; -*) say "package.sh: unknown option $1"; exit 2;; *) pkgs+=("$1"); shift;; esac; done
[ -n "$version" ] || { version=$(tr -d '[:space:]' <VERSION); git diff --quiet HEAD 2>/dev/null || version+=-dirty; }
[ ${#pkgs[@]} -gt 0 ] || mapfile -t pkgs < <(jq -r '.packages | keys[]' wf/layers.json)
epoch=$(git log -1 --format=%ct 2>/dev/null || date +%s)
mkdir -p "$out"; out=$(cd "$out" && pwd); stage=$(mktemp -d); trap 'rm -rf "$stage"' EXIT
for p in "${pkgs[@]}"; do
  jq -e --arg p "$p" '.packages[$p]' wf/layers.json >/dev/null || { say "package.sh: no package $p in wf/layers.json"; exit 2; }
  name=wf-$p-$version; d=$stage/$name; mkdir -p "$d"
  while IFS= read -r e; do   # the entries of the layers of the package: a file, or a folder (its files)
    [ -e "$e" ] || { say "package.sh: wf/layers.json names $e, which does not exist"; exit 1; }
    if [ -d "$e" ]; then find "$e" -type f -not -path '*/__pycache__/*' -not -name '*.pyc'; else echo "$e"; fi
  done < <(jq -r --arg p "$p" '.packages[$p][] as $l | .[$l] | ((.template[]?, .sources[]?) | "template/" + .), .tools[]?' wf/layers.json) | sort -u | while IFS= read -r f; do
    mkdir -p "$d/$(dirname "$f")"; cp -p "$f" "$d/$f"
  done
  cp -p wf/install.sh "$d/install.sh"
  jq -r --arg p "$p" --arg v "$version" '. as $m | .packages[$p] as $ls | "package=\($p)\nversion=\($v)\nlayers=\($ls | join(" "))\nprofiles=\([$m.profiles | to_entries[] | select(.value - $ls == []) | .key] | join(" "))"' wf/layers.json >"$d/PACKAGE"
  tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner -C "$stage" -czf "$out/$name.tar.gz" "$name"
  say "built $out/$name.tar.gz ($(find "$d" -type f | wc -l) files, $(du -k "$out/$name.tar.gz" | cut -f1) KiB)"
done
(cd "$out" && sha256sum wf-*-"$version".tar.gz >SHA256SUMS)
say "checksums: $out/SHA256SUMS"
