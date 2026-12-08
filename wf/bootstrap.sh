#!/bin/bash
# Idempotent: creates accounts, repos, settings, protection, labels, milestones and webhooks from wf/host-forgejo.yml.
# usage: bootstrap.sh            (whole environment)
# Sourced by env-check.sh, which calls provision_repo NAME PROFILE to build scratch copies of a profile.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CFG_JSON=$(cfg json)
jqc() { jq -r "$@" <<<"$CFG_JSON"; }

ensure_user() { # USER: account, password file and a token with the scopes from wf.yml
  local u=$1 env=$STATE/$1.env scopes tok
  if [ ! -f "$env" ]; then
    ( umask 077; printf 'WF_USER=%s\nWF_PASSWORD=%s\nWF_TOKEN=\n' "$u" "$(rand_hex)" >"$env" )
  fi
  . "$env"
  if [ "$(api_raw wf-admin GET "/users/$u")" != 200 ]; then
    jq -n --arg u "$u" --arg e "$u@$EMAIL_DOMAIN" --arg p "$WF_PASSWORD" \
      '{username: $u, email: $e, password: $p, must_change_password: false, send_notify: false}' |
      api wf-admin POST /admin/users - >/dev/null
  fi
  if [ -z "$WF_TOKEN" ] || [ ! -f "$(hdr "$u")" ]; then
    scopes=$(jqc -c ".accounts[\"$u\"].scopes")
    curl -sS -o /dev/null -X DELETE -K <(printf 'user = "%s:%s"\n' "$u" "$WF_PASSWORD") "$BASE/api/v1/users/$u/tokens/wf" || true
    tok=$(curl -fsS -K <(printf 'user = "%s:%s"\n' "$u" "$WF_PASSWORD") -X POST -H 'Content-Type: application/json' \
      -d "$(jq -n --argjson s "$scopes" '{name: "wf", scopes: $s}')" "$BASE/api/v1/users/$u/tokens" | jq -r .sha1)
    [ -n "$tok" ] && [ "$tok" != null ] || { say "token creation failed for $u"; return 1; }
    sed -i "s/^WF_TOKEN=.*/WF_TOKEN=$tok/" "$env"
    ( umask 077; printf 'Authorization: token %s\n' "$tok" >"$(hdr "$u")" )
  fi
}

# Seeds for an empty repository (OWNER NAME, then their own arguments): the first commit on main.
seed_dir() { # OWNER NAME DIR: DIR's files as one commit
  local tmp; tmp=$(mktemp -d); cp -a "$3/." "$tmp/" && git -C "$tmp" init -q -b main && seed_commit "$1" "$2" "$tmp"; }
seed_mounted() { # OWNER NAME DIR OWNER/TASKS: DIR with the template mounted on it, as one commit
  local tmp; tmp=$(mktemp -d); mounted_copy "$3" "$tmp" "$1/$2" "$4" || { say "mount on $3 failed"; return 1; }; seed_commit "$1" "$2" "$tmp"; }
seed_push() { # OWNER NAME DIR: the project's own history (its HEAD becomes main)
  git_as wf-admin -C "$3" push -q "$BASE/$1/$2.git" HEAD:refs/heads/main; }
seed_commit() { # OWNER NAME TMPDIR
  git -C "$3" add -A && git -C "$3" -c user.name=operator -c "user.email=operator@$EMAIL_DOMAIN" commit -q -m "chore: initial content of $2" &&
    git_as wf-admin -C "$3" push -q "$BASE/$1/$2.git" main; local rc=$?; rm -rf "$3"; return $rc; }

# The API creates discord webhooks without the "meta" the delivery needs (every delivery then fails), so the hook
# is created through the web form of the repo owner and only its events and URL are then set through the API.
web_create_discord_hook() { # OWNER REPO URL
  local jar=$STATE/.jar.$$ WF_USER WF_PASSWORD WF_TOKEN
  . "$STATE/$1.env"
  curl -sS -c "$jar" -o /dev/null "$BASE/user/login"
  curl -sS -b "$jar" -c "$jar" -o /dev/null -K <(printf 'data-urlencode = "user_name=%s"\ndata-urlencode = "password=%s"\n' "$WF_USER" "$WF_PASSWORD") "$BASE/user/login"
  curl -fsS -b "$jar" -o /dev/null -X POST --data-urlencode "payload_url=$3" --data-urlencode "username=workflow" \
    --data-urlencode "events=push_only" --data-urlencode "active=on" "$BASE/$1/$2/settings/hooks/discord/new"
  rm -f "$jar"
}

# Other hook types: the API accepts action_run_* events on create but silently drops them on PATCH, so a hook whose
# events differ is deleted and created again with the full list.
ensure_hook() { # OWNER REPO URL EVENTS_JSON [TYPE=discord]
  local id type=${5:-discord} cfg cur
  cfg=$(jq -nc --arg u "$3" '{url: $u, content_type: "json"}')
  cur=$(api wf-admin GET "/repos/$1/$2/hooks" | jq -c --arg u "$3" '[.[] | select(.config.url == $u)][0] // empty')
  id=$(jq -r '.id // empty' <<<"$cur")
  if [ "$type" != discord ]; then
    if [ -n "$id" ] && [ "$(jq -cS '.events | sort' <<<"$cur")" = "$(jq -cS 'sort' <<<"$4")" ]; then return 0; fi
    [ -z "$id" ] || api wf-admin DELETE "/repos/$1/$2/hooks/$id" >/dev/null
    api wf-admin POST "/repos/$1/$2/hooks" "$(jq -nc --arg t "$type" --argjson e "$4" --argjson c "$cfg" '{type: $t, active: true, events: $e, config: $c}')" >/dev/null
    return 0
  fi
  if [ -z "$id" ]; then
    web_create_discord_hook "$1" "$2" "$3"
    id=$(api wf-admin GET "/repos/$1/$2/hooks" | jq -r --arg u "$3" '[.[] | select(.config.url == $u)][0].id')
  fi
  api wf-admin PATCH "/repos/$1/$2/hooks/$id" "$(jq -nc --argjson e "$4" --argjson c "$cfg" '{active: true, events: $e, config: $c}')" >/dev/null
}

provision_repo() { # NAME PROFILE [SEED ARGS...]: create/refresh one repo from a profile of wf.yml (app or tasks); an empty repo
  # is filled by the seed (seed_dir, seed_mounted, seed_push). PROJECT_DIR set: the protected files come from its .claude/wf.json
  local name=$1 prof=$2 owner private u branch rule files hook url; shift 2
  owner=$(jqc ".repos[\"$prof\"].owner"); private=$(jqc ".repos[\"$prof\"].private")
  if [ "$(api_raw wf-admin GET "/repos/$owner/$name")" != 200 ]; then
    api wf-admin POST "/admin/users/$owner/repos" \
      "$(jq -n --arg n "$name" --argjson p "$private" '{name: $n, private: $p, default_branch: "main", auto_init: false}')" >/dev/null
  fi
  for u in $(jqc ".repos[\"$prof\"].collaborators | keys[]"); do
    api wf-admin PUT "/repos/$owner/$name/collaborators/$u" \
      "$(jq -n --arg p "$(jqc ".repos[\"$prof\"].collaborators[\"$u\"]")" '{permission: $p}')" >/dev/null
  done
  if [ $# -gt 0 ] && [ "$(api wf-admin GET "/repos/$owner/$name" | jq -r .empty)" = true ]; then "$1" "$owner" "$name" "${@:2}" || return 1; fi
  api wf-admin PATCH "/repos/$owner/$name" "$(jqc -c ".repos[\"$prof\"].settings")" >/dev/null

  local open=; [ "$prof" != app ] || [ $# -gt 0 ] || [ "$(api_raw wf-admin GET "/repos/$owner/$name/branches/main")" = 200 ] || open=1   # an app with no seed and no main yet is left open: the user pushes main first, the protection follows
  for branch in $([ -n "$open" ] || jqc ".repos[\"$prof\"].protection | keys[]"); do
    files=; [ "$(jqc ".repos[\"$prof\"].protection[\"$branch\"].protect_class_c // false")" = true ] && files=$(cfg protected ${PROJECT_DIR:-})
    rule=$(jqc -c --arg b "$branch" --arg f "$files" \
      ".repos[\"$prof\"].protection[\$b] | del(.protect_class_c) | . + {branch_name: \$b} | if \$f != \"\" then . + {protected_file_patterns: \$f} else . end")
    if [ "$(api_raw wf-admin GET "/repos/$owner/$name/branch_protections/$branch")" = 200 ]; then
      api wf-admin PATCH "/repos/$owner/$name/branch_protections/$branch" "$rule" >/dev/null
    else
      api wf-admin POST "/repos/$owner/$name/branch_protections" "$rule" >/dev/null
    fi
  done

  jqc ".repos[\"$prof\"].labels // [] | .[] | @base64" | while read -r l; do
    l=$(base64 -d <<<"$l")
    api wf-admin GET "/repos/$owner/$name/labels?limit=50" | jq -e --arg n "$(jq -r .name <<<"$l")" 'any(.[]; .name == $n)' >/dev/null ||
      api wf-admin POST "/repos/$owner/$name/labels" "$l" >/dev/null
  done
  for m in $(jqc ".repos[\"$prof\"].milestones // [] | .[]"); do
    api wf-admin GET "/repos/$owner/$name/milestones?state=all" | jq -e --arg n "$m" 'any(.[]; .title == $n)' >/dev/null ||
      api wf-admin POST "/repos/$owner/$name/milestones" "$(jq -n --arg t "$m" '{title: $t}')" >/dev/null
  done

  if [ "$(cfg get notify)" = true ]; then   # (an `&&` list here would make the function return 1 when notify is false)
    jqc ".repos[\"$prof\"].webhooks // [] | .[] | @base64" | while read -r hook; do
      hook=$(base64 -d <<<"$hook")
      ensure_hook "$owner" "$name" "http://receiver:9000$(jq -r .path <<<"$hook")" "$(jq -c .events <<<"$hook")" "$(jq -r '.type // "discord"' <<<"$hook")"
    done
  fi
}

bootstrap_all() {
  local u r
  for u in $(jqc '.accounts | to_entries[] | select(.value.admin != true) | .key'); do ensure_user "$u"; done
  local app tasks owner; app=$(jqc .sample.app); tasks=$(jqc .sample.tasks); owner=$(jqc .repos.app.owner)
  [ -d "$WF_ROOT/$(jqc .sample.app_content)" ] || { say "no sample project here: only the accounts are made"; return 0; }   # (a package carries no sample)
  provision_repo "$app" app seed_mounted "$WF_ROOT/$(jqc .sample.app_content)" "$owner/$tasks" && say "repo $app ready"
  provision_repo "$tasks" tasks seed_dir "$WF_ROOT/$(jqc .sample.tasks_content)" && say "repo $tasks ready"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then bootstrap_all; fi
