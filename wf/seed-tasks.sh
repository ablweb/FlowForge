#!/bin/bash
# Creates the benchmark tasks (wf/tasks/*.md) as issues of sample-tasks, once each (matched by title);
# an existing task gets its body updated when the file changed.
# File format: "title: ..." and "labels: a, b" header lines, a "---" line, then the issue body.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

REPO=operator/sample-tasks
MILESTONE=bench-1
labels=$(api operator GET "/repos/$REPO/labels?limit=50")
milestone=$(api operator GET "/repos/$REPO/milestones?state=all" | jq -r --arg m "$MILESTONE" '.[] | select(.title == $m) | .id')
existing=$(api operator GET "/repos/$REPO/issues?state=all&type=issues&limit=50")

for f in "$WF_ROOT"/wf/tasks/*.md; do
  title=$(sed -n 's/^title: //p;/^---$/q' "$f")
  body=$(sed '1,/^---$/d' "$f")
  cur=$(jq -c --arg t "$title" '.[] | select(.title == $t)' <<<"$existing")
  if [ -n "$cur" ]; then
    if [ "$(jq -r .body <<<"$cur")" != "$body" ]; then
      n=$(jq -r .number <<<"$cur"); api operator PATCH "/repos/$REPO/issues/$n" "$(jq -nc --arg b "$body" '{body: $b}')" >/dev/null; say "task #$n: body updated"
    fi
    continue
  fi
  ids=$(sed -n 's/^labels: //p;/^---$/q' "$f" | tr ',' '\n' | sed 's/^ *//;s/ *$//' |
    jq -R --argjson all "$labels" '. as $n | $all[] | select(.name == $n) | .id' | jq -cs .)
  n=$(jq -n --arg t "$title" --arg b "$body" --argjson l "$ids" --argjson m "$milestone" \
    '{title: $t, body: $b, labels: $l, milestone: $m}' | api operator POST "/repos/$REPO/issues" - | jq -r .number)
  say "task #$n: $title"
done
