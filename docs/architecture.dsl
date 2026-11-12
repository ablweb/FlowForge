/*
 * C4 model (Structurizr DSL) of the CURRENT state of ~/Projects/agentForge: the `wf` workflow project,
 * as built in docs/findings.md and docs/phase2.md (phase 2, tested 2026-11-11). The old Python supervisor (`forge/`, now in
 * ../agentForge.old) is not part of it. Not modelled because it does not exist yet: a dispatcher, managed
 * settings in /etc/claude-code, a GitHub host pass, per-task model/effort choice.
 * Render: structurizr-cli export -workspace docs/architecture.dsl -format mermaid  (or Structurizr Lite)
 */
workspace "agentForge wf (current state)" "Forgejo + Claude Code workflow with risk-class merge rules and a file-tools-only agent zone" {

    !identifiers hierarchical

    model {
        operator = person "Operator" "The user, in the Claude Code GUI, or any main session acting for them. Hands tasks to subagents, lands class C files, force-merges."

        anthropic = softwareSystem "Anthropic API" "Model calls made by Claude Code sessions." "External"

        forgejo = softwareSystem "Local Forgejo stack (podman, port 3100)" "Git host, CI and notifications. Rootless podman, separate from the agentForge dev instance." {
            server = container "Forgejo server" "Repos, PRs, CODEOWNERS review requests, branch protection, protected file patterns, REST API, webhooks." "Forgejo 16.0.7"
            runner = container "Actions runner" "Runs .forgejo/workflows/ci.yml in the wf-tools job image; posts the 'ci / ci (pull_request)' status." "forgejo-runner 13.2.1"
            mailpit = container "Mailpit" "Catches review-request and failed-run mail." "Mailpit 1.33.0"
            receiver = container "Webhook receiver" "Stub that answers 204 like Discord and logs every delivery to JSONL." "Python (receiver.py)"
            appRepo = container "operator/sample-app" "Code repo: main protected, squash only, CODEOWNERS from risk classes." "Git repo" "Repo"
            tasksRepo = container "operator/sample-tasks" "Task issues with risk and status labels. bot-review and bot-merge have no access." "Git repo" "Repo"
        }

        wf = softwareSystem "wf (this repo)" "Declarative config, bootstrap, narrow forge tool, hook that starts the pipeline, landing tool and test harnesses." {
            wfyml = container "wf.yml" "Defaults and forge rules: accounts and scopes, risk classes A/B/C with their approvers, agent classes and roles, CI defaults, repo settings and protection, webhooks." "YAML" "Config"
            cfg = container "cfg.py" "Reads wf.yml and a project's .claude/wf.json; renders CODEOWNERS (Go regexes), protected_file_patterns, path classify, and the project settings (agent allow-list, Edit/Read denies, the three hooks); checks rules and roles." "Python"
            lib = container "lib.sh" "Shared helpers (the template's .claude/hooks/lib.sh): token files in the per-user state folder (mode 700), api and git_as wrappers so no token is on a command line." "Bash"
            forgejoSh = container "forgejo.sh" "up/down/status/reset of the podman stack; api and git helpers." "Bash"
            bootstrap = container "bootstrap.sh" "Idempotent: accounts, tokens, repos, settings, protection, labels, milestones, webhooks from wf.yml. seed-tasks.sh loads wf/tasks/*.md as issues." "Bash"
            forgeTool = container "forge" "The pipeline's forge access: fixed verbs per role (dev, review); called by the hook, never by an agent. No commit status, review-request edit or comment-only review. Refuses class C pushes and files outside the checkout." "Bash"
            landSh = container "Operator tools" "Operator tools: land.sh (class C through a PR and a force-merge), apply.sh (rules), upgrade.sh (template files), mount.sh and setup.sh (a project onto the forge), task.sh (review labels from the operator policy), status.sh, approve.sh (the operator's own review), waive.sh (drop a review request in an exception)." "Bash"
            envCheck = container "env-check.sh" "74-row regression of forge behaviour and forge tool (docs/data/env-check-last.txt); phase2-check.sh (65 rows) checks the hook, jail, mount and operator tools." "Bash" "Test"
            template = container "template/" "What mount.sh copies into a project: .claude/agents (developer, tester, reviewer), .claude/skills/wf-operator, .claude/hooks (pipeline hook, agent-start, before-agent, forge tool, jail, helpers), the CI file, a CLAUDE.md skeleton; mount.sh generates settings.json, wf.json and CODEOWNERS. sample-app/ is a plain project pushed with it mounted." "Files" "Config"
            hook = container "agent-done.sh" "SubagentStop hook, host side: developer finished -> formats and commits its files on agent/t<N>, rebase, jailed quick check, push, PR, merge scheduled, wait for CI (red goes back to the developer), review packet; reviewer finished -> posts the verdict of its final message." "Bash"
            subagents = container "Developer and reviewer subagents" "Claude Code subagents started by the operator; the developer in its own git worktree. File tools only (no shell, no git, no network); read and write allowed only on src, tests, docs and top-level *.md; no forge access." "Claude Code permissions" "Agent"
        }

        # people
        operator -> wf.landSh "Lands class C files" "CLI"
        operator -> wf.forgejoSh "Brings the stack up and down" "CLI"
        operator -> wf.bootstrap "Provisions the environment" "CLI"
        operator -> forgejo.server "Force-merges, reviews class C" "Web / API (operator token)"

        # configuration flow
        wf.cfg -> wf.wfyml "Reads"
        wf.bootstrap -> wf.cfg "Gets settings, CODEOWNERS, protected patterns"
        wf.bootstrap -> forgejo.server "Creates accounts, repos, protection, hooks" "REST API (wf-admin)"
        wf.bootstrap -> wf.template "Pushes as first commit of sample-app"
        wf.forgejoSh -> forgejo.server "Starts and stops" "podman"
        wf.forgejoSh -> forgejo.runner "Starts and stops" "podman"
        wf.forgejoSh -> forgejo.mailpit "Starts and stops" "podman"
        wf.forgejoSh -> forgejo.receiver "Starts and stops" "podman"

        # agent session
        wf.subagents -> anthropic "Model calls" "HTTPS (Claude Code itself)"
        operator -> wf.subagents "Hands over a task or a branch" "Agent tool"
        wf.subagents -> wf.hook "Finishing triggers it" "SubagentStop"
        wf.hook -> wf.forgeTool "Push, PR, merge schedule, CI wait, review" "bash"
        wf.forgeTool -> forgejo.server "Push, PR, CI log, labels, reviews, merge as bot-dev, bot-review or bot-merge" "REST API / git (bot tokens)"
        wf.landSh -> forgejo.server "PR and force-merge as operator" "REST API / git"

        # forgejo internals
        forgejo.server -> forgejo.appRepo "Stores"
        forgejo.server -> forgejo.tasksRepo "Stores"
        forgejo.server -> forgejo.runner "Dispatches workflow runs"
        forgejo.runner -> forgejo.server "Posts CI status and logs"
        forgejo.server -> forgejo.mailpit "Review-request and failed-run mail" "SMTP"
        forgejo.server -> forgejo.receiver "pull_request, push, action_run_* events" "Webhooks /app /ci /tasks"

        # tests
        wf.envCheck -> forgejo.server "Probes protection, merge rules, forge tool" "REST API"
        wf.envCheck -> wf.forgeTool "Exercises verbs"
    }

    views {
        systemContext wf "Context" "wf and the systems it depends on." {
            include *
            autolayout lr
        }

        container wf "WfContainers" "What is inside wf: config, tools, the agent zone, tests." {
            include *
            autolayout lr
        }

        container forgejo "ForgejoContainers" "The local Forgejo stack." {
            include *
            autolayout lr
        }

        styles {
            element "Person" {
                shape Person
                background #08427b
                color #ffffff
            }
            element "Software System" {
                background #1168bd
                color #ffffff
            }
            element "External" {
                background #999999
                color #ffffff
            }
            element "Container" {
                background #438dd5
                color #ffffff
            }
            element "Config" {
                shape Folder
            }
            element "Repo" {
                shape Cylinder
            }
            element "Agent" {
                shape Hexagon
                background #2e7d32
            }
            element "Test" {
                background #7a7a7a
            }
        }
    }
}
