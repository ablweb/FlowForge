#!/bin/bash
# release.sh OWNER/REPO [--dry]: publishes the packages as a GitHub release of OWNER/REPO with the operator's token (the state folder, github/operator.token). The repository's
# description is the first paragraph of README.md under its title (one line, the same words as the top of the README).
# The tree must be clean and VERSION committed (--dry does not need it). It builds the three packages (package.sh) at the version of the file VERSION, makes the repository (public) when it does
# not exist and the token's account is OWNER, pushes HEAD to main of it when main is empty or HEAD follows it, and attaches the three archives and SHA256SUMS to the release
# v<VERSION>, which it refuses to replace. --dry builds and reads, and publishes nothing.
set -euo pipefail
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"
repo=${1:?OWNER/REPO}; dry=; [ "${2:-}" != --dry ] || dry=1
[[ $repo == */* ]] || { say "release.sh: the repository is OWNER/REPO"; exit 2; }
cd "$WF_ROOT"; [ -n "$dry" ] || [ -z "$(git status --porcelain)" ] || { say "release.sh: the working tree is not clean (commit first)"; exit 2; }
version=$(tr -d '[:space:]' <VERSION); tag=v$version; head=$(git rev-parse HEAD); desc=$(awk 'NR > 1 && NF {print; exit}' README.md)
die() { say "release.sh: $*"; exit 2; }; num() { :; }; [ -n "$desc" ] && [ ${#desc} -le 350 ] || die "README.md: the line under the title is the repository description (1 to 350 characters)"
APP=$repo TASKS= U=operator; . "$HOOKS/host-github.sh"; host_init
login=$(api operator GET /user | jq -r .login); [ "$login" = "${repo%%/*}" ] || die "the token is the account $login, not ${repo%%/*}"
dist=$(mktemp -d); trap 'rm -rf "$dist"' EXIT; "$WF_ROOT/wf/package.sh" --out "$dist" >&2
if api operator GET "/repos/$repo" >/dev/null 2>&1; then exists=1; else exists=; fi
if [ -n "$exists" ] && api operator GET "/repos/$repo/releases/tags/$tag" >/dev/null 2>&1; then die "$repo has the release $tag already"; fi
[ -z "$dry" ] || { say "dry: would $([ -n "$exists" ] || echo 'make the public repository ' )push $head to main of $repo and publish $tag with $(ls "$dist" | tr '\n' ' ')"; exit 0; }
[ -n "$exists" ] || { api operator POST /user/repos "$(jq -nc --arg n "${repo#*/}" --arg d "$desc" '{name: $n, private: false, has_issues: true, has_wiki: false, description: $d}')" >/dev/null; say "made $repo (public)"; }
api operator PATCH "/repos/$repo" "$(jq -nc --arg d "$desc" '{description: $d}')" >/dev/null   # the description follows the README
git_as operator push -q "https://github.com/$repo.git" "$head:refs/heads/main"; say "pushed $head to main"
rel=$(api operator POST "/repos/$repo/releases" "$(jq -nc --arg t "$tag" --arg c "$head" --arg b "FlowForge $version: the packages wf-ci, wf-agents and wf-full. Unpack one, then ./install.sh PROJECT OWNER/APP --host github|forgejo [--profile ci|agents]. SHA256SUMS covers the three." '{tag_name: $t, target_commitish: $c, name: $t, body: $b}')")
id=$(jq -r .id <<<"$rel"); tok=$(gh_token operator)
for f in "$dist"/*; do   # an asset goes to uploads.github.com, with the token kept out of the argument list
  code=$(curl -4 -sS -o /dev/null -w '%{http_code}' -X POST -K <(printf 'header = "Authorization: Bearer %s"\n' "$tok") -H 'Content-Type: application/octet-stream' \
    --data-binary @"$f" "https://uploads.github.com/repos/$repo/releases/$id/assets?name=$(basename "$f")") || code=000
  [ "${code:0:1}" = 2 ] || die "the upload of $(basename "$f") failed ($code)"; say "attached $(basename "$f")"; done
say "released: $(jq -r .html_url <<<"$rel")"
