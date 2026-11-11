#!/bin/bash
# SubagentStart hook (matcher developer|reviewer): tells the agent its environment in a few lines, as context before its first
# prompt. The tools are read from the agent's own file (.claude/agents/<name>.md, `tools:`), so the list is never written twice.
# It names no folder: what an agent may read or change is the system's business, not part of what it is told.
in=$(cat); type=$(jq -r '.agent_type // ""' <<<"$in")
f=${CLAUDE_PROJECT_DIR:-.}/.claude/agents/$type.md
[ -f "$f" ] || exit 0
tools=$(sed -n '1,/^---$/{s/^tools:[[:space:]]*//p}' "$f" | sed -n 1p)
case $type in
  developer) role="You work in your own git worktree of the project and change its files. The pipeline does the rest: when you finish it commits your files, runs the project's quick check and CI, and sends you the log only if one fails; checklist items such as \`make ci\` is green are its to verify, not yours. The project's build and CI files are not part of your view. The task names its target files: start there.";;
  reviewer) role="You review one pull request from the review packet your prompt names. Your final message is posted as the review.";;
  *) exit 0;;
esac
msg="Environment."; [ -z "$tools" ] || msg+=" Your tools: $tools."
case ",${tools// /}," in *,Bash,*) ;; *) msg+=" You have no shell, git or network, so you cannot run tests or the build: reason from the files.";; esac
jq -nc --arg m "$msg $role" '{hookSpecificOutput: {hookEventName: "SubagentStart", additionalContext: $m}}'
