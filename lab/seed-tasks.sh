#!/bin/bash
# Creates the benchmark tasks (lab/tasks/*.md) as issues of sample-tasks, once each (matched by title).
# File format: "title: ..." and "labels: a, b" header lines, a "---" line, then the issue body.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

REPO=lab-owner/sample-tasks
MILESTONE=bench-1
labels=$(api lab-owner GET "/repos/$REPO/labels?limit=50")
milestone=$(api lab-owner GET "/repos/$REPO/milestones?state=all" | jq -r --arg m "$MILESTONE" '.[] | select(.title == $m) | .id')
existing=$(api lab-owner GET "/repos/$REPO/issues?state=all&type=issues&limit=50")

for f in "$LAB_ROOT"/lab/tasks/*.md; do
  title=$(sed -n 's/^title: //p;/^---$/q' "$f")
  if jq -e --arg t "$title" 'any(.[]; .title == $t)' <<<"$existing" >/dev/null; then continue; fi
  ids=$(sed -n 's/^labels: //p;/^---$/q' "$f" | tr ',' '\n' | sed 's/^ *//;s/ *$//' |
    jq -R --argjson all "$labels" '. as $n | $all[] | select(.name == $n) | .id' | jq -cs .)
  body=$(sed '1,/^---$/d' "$f")
  n=$(jq -n --arg t "$title" --arg b "$body" --argjson l "$ids" --argjson m "$milestone" \
    '{title: $t, body: $b, labels: $l, milestone: $m}' | api lab-owner POST "/repos/$REPO/issues" - | jq -r .number)
  say "task #$n: $title"
done
