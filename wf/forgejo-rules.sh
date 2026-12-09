#!/bin/bash
# forgejo-rules.sh: sourced (setup.sh as the operator, bootstrap.sh as the stack's admin). rules_apply AS PROFILE OWNER NAME [open] sets one repository of a project to the rules of
# wf/host-forgejo.yml for PROFILE (app or tasks): collaborators (BOTS=0: none, and only the operator on the whitelists: the ci package has no bots), settings, protection of main (from the project's own class C when PROJECT_DIR is set; `open`: none yet), labels, milestones.
CFG_JSON=${CFG_JSON:-$(cfg json)}
jqc() { jq -r "$@" <<<"$CFG_JSON"; }

rules_apply() {
  local as=$1 prof=$2 owner=$3 name=$4 open=${5:-} u branch rule files
  for u in $([ "${BOTS:-1}" = 0 ] || jqc ".repos[\"$prof\"].collaborators | keys[]"); do
    api "$as" PUT "/repos/$owner/$name/collaborators/$u" \
      "$(jq -n --arg p "$(jqc ".repos[\"$prof\"].collaborators[\"$u\"]")" '{permission: $p}')" >/dev/null
  done
  api "$as" PATCH "/repos/$owner/$name" "$(jqc -c ".repos[\"$prof\"].settings")" >/dev/null

  for branch in $([ -n "$open" ] || jqc ".repos[\"$prof\"].protection | keys[]"); do
    files=; [ "$(jqc ".repos[\"$prof\"].protection[\"$branch\"].protect_class_c // false")" = true ] && files=$(cfg protected ${PROJECT_DIR:-})
    rule=$(jqc -c --arg b "$branch" --arg f "$files" --arg bots "${BOTS:-1}" \
      ".repos[\"$prof\"].protection[\$b] | del(.protect_class_c) | . + {branch_name: \$b} | if \$f != \"\" then . + {protected_file_patterns: \$f} else . end
       | if \$bots == \"0\" then (if has(\"merge_whitelist_usernames\") then .merge_whitelist_usernames = [\"operator\"] else . end) | (if has(\"approvals_whitelist_username\") then .approvals_whitelist_username = [\"operator\"] else . end) else . end")
    if [ "$(api_raw "$as" GET "/repos/$owner/$name/branch_protections/$branch")" = 200 ]; then
      api "$as" PATCH "/repos/$owner/$name/branch_protections/$branch" "$rule" >/dev/null
    else
      api "$as" POST "/repos/$owner/$name/branch_protections" "$rule" >/dev/null
    fi
  done

  jqc ".repos[\"$prof\"].labels // [] | .[] | @base64" | while read -r l; do
    l=$(base64 -d <<<"$l")
    api "$as" GET "/repos/$owner/$name/labels?limit=50" | jq -e --arg n "$(jq -r .name <<<"$l")" 'any(.[]; .name == $n)' >/dev/null ||
      api "$as" POST "/repos/$owner/$name/labels" "$l" >/dev/null
  done
  for m in $(jqc ".repos[\"$prof\"].milestones // [] | .[]"); do
    api "$as" GET "/repos/$owner/$name/milestones?state=all" | jq -e --arg n "$m" 'any(.[]; .title == $n)' >/dev/null ||
      api "$as" POST "/repos/$owner/$name/milestones" "$(jq -n --arg t "$m" '{title: $t}')" >/dev/null
  done
}
