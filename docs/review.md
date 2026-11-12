# Review of the two benchmark tests

Terms: [GLOSSARY.md](GLOSSARY.md). Data per agent: [data/benchmarks.xml](data/benchmarks.xml). Raw tables: `data/*.txt`.

## What was tested and why

The same six tasks (README typo A, `truncate` B, word boundary B, unique words B, CI timeout C, `--top N` B), the same model
(`claude-sonnet-5-5`), on a freshly recreated `sample-app`. In both tests the **operator is this session**: it ran the script
(T1) or the benchmark (T2). The operator is not measured. What is compared is the **agents**: the developer and reviewer.

| | T1 Scripted launcher | T2 Native baseline |
|---|---|---|
| How agents are started | The operator runs a script: one command per developer session, reviewer session, merge | The operator hands the task to developer and reviewer subagents (Agent tool) |
| Agent runs as | Its own top-level session in a fresh clone | A subagent in its own worktree |
| Forge steps (task, push, PR, CI wait, review post) | The agent runs them itself with `forge` verbs | A hook runs them when the agent finishes |
| Status | Superseded: proved the isolation works | Current: the baseline a dispatcher has to beat |

T2 needs something to call the Agent tool, so the benchmark starts one **test driver** per task (a session the script starts). It stands in for
the operator, is not part of the workflow, and is excluded from every number below (its cost is in the XML).

## What the agents received

| | T1 developer | T2 developer | T1 reviewer | T2 reviewer |
|---|---|---|---|---|
| Prompt | `Task #N.` (8 chars) | `Task #N: <title>. <issue body>` (582 chars for task 2) | `Review PR #N.` | `Review the branch agent/tN (task: <title>).` (68 chars) |
| How it learns the task or the code | calls `forge dev task-show N` | the text is in the prompt | clone at the PR head, `forge review pr-show` and `pr-diff` | own worktree, branch in the same repository (`git diff refs/wf/main...BRANCH`) |
| Instructions file | 23 lines, about 440 tokens (steps full of `forge` calls) | 16 lines, about 210 tokens | 14 lines, about 250 tokens | 16 lines, about 215 tokens |
| Appended system prompt | about 50 tokens (forge and repo paths) | none | same as T1 developer | none |
| `CLAUDE.md` | 8 lines, about 165 tokens | 9 lines, about 185 tokens | same | same |
| Tools | Read, Edit, Write, Grep, Glob, Bash | same | Read, Grep, Glob, Bash, Write | same |
| Forge access | runs `forge dev` verbs itself | none (hook) | runs `forge review` verbs itself | none (hook) |
| **Starting context** (first request) | **8.7k tokens** | **7.5k to 7.7k** | **8.1k** | **7.1k to 7.2k** |

Reading it: the prompt plus the instructions are small in both (about 0.5k to 0.8k tokens). Most of the starting context (about
7k) is Claude Code's own system prompt and tool definitions, which neither test controls. T2 starts about 1k smaller because the
agent no longer carries `forge` instructions.

## Results: agents only (tasks 1, 2, 3, 4, 6; task 5 has no agent in T2)

| | T1 | T2 | Change |
|---|---|---|---|
| Cost | $0.480 | $0.340 | −29 % |
| Model requests (turns) | 85 | 47 | −45 % |
| of which developer | $0.348, 63 requests | $0.213, 30 requests | −39 % |
| of which reviewer | $0.132, 22 requests | $0.127, 17 requests | −4 % |
| Output tokens | 14.7k | 11.7k | −21 % |
| Cache read tokens | 797k | 426k | −47 % |
| Cache write tokens | 63.2k (1-hour) | 72.0k (5-minute) | +14 % |
| Operator touches (all six tasks) | 16 | 6 | −63 % |

Every task merged in both tests, every CI run was green at the first push, no change was requested. Wall time is not compared:
T1's is the agents' session time, T2's includes the test driver and the hook's CI waits.

**Where the $0.14 difference comes from:**

| Part | Effect |
|---|---|
| Cache-write price: subagents write 5-minute entries ($2.50 per million tokens), top-level sessions 1-hour entries ($4.00) | −$0.108 |
| Fewer cache-read tokens (fewer requests) | −$0.037 |
| Less output | −$0.030 |
| More cache-write tokens | +$0.035 |
| **Total** | **−$0.140** |

So most of the saving (77 %) is the cheaper price class Claude Code gives subagents, not less work. The real work saving is
the 45 % fewer requests: the hook took the forge steps (read the task, set status, push, open the PR, wait for CI) away from the
developer, 63 requests down to 30. At equal cache-write prices T2's agents would cost $0.448, 7 % below T1.

## Where an agent's cost goes (T2, measured)

| | Developer | Reviewer |
|---|---|---|
| Requests (five tasks) | 30 | 17 |
| Output tokens ($10 per million) | 38 % of the cost | 29 % |
| Cache write ($2.50 per million) | 49 % | 60 % |
| Cache read ($0.10 per million) | 14 % | 11 % |
| Fixed start-up (first request's cache write) | 22 % | 29 % |
| Final answer: share of the output tokens | 20 % | 30 % |
| Read-only requests (looking at files, not changing anything) | 11, at most 13 % of the cost | 5, at most 5 % |

- Per token, output costs 100 times a cache read and 4 times a cache write. An agent's context is mostly cached, so output is
  only 29 % to 38 % of its cost and writing new context is 49 % to 60 %.
- The developer already reads the target files in one batched command: task 2 is 4 requests (read, write, commit, answer).
- Showing the target code in the prompt moves those tokens from a tool result to the prompt: they are written to the cache either
  way. It only removes the read request (its output and one re-read of the context): at most about 10 % of the agents' cost
  (an upper bound; in practice about half), and the operator must pick the right excerpt. The sample project has two source files,
  so exploration is cheap here; the effect would grow with the project, and so would the risk of a wrong excerpt.
- Output that could shrink: the final answers are 20 % to 30 % of the output although the instructions say "one line".

## Touches

A **touch** is one action the operator must do to move work forward. T1: every script call (developer, reviewer, merge, plus
`land.sh`), 2 to 3 per task. T2: one prompt per task, the hook does the rest. It measures human effort, not model cost.

## Model and cost conversion

Every recorded model reply of both tests used `claude-sonnet-5-5`, so there was no model mixing. Claude Code converts tokens to
USD per model; the prices in the XML were derived from the data (they reproduce T1's reported cost per session within 0.09 %
and T2's reported run cost to four decimals on all five tasks), so the per-agent costs are exact for this model. An earlier
version of this review split the cost with generic price ratios that do not fit this model; that is replaced.

## What the data cannot say

- One run per test: no spread. A difference of a few percent is noise.
- The operator's own cost (this session) is measured in neither test; it depends on how the operator works (one long session or one per task).
- No red CI and no change request happened: the cost of a fix loop or a second review round is not here.
- T1's task 3 resumed the developer session of task 2 and carries its history; it is not comparable with a fresh run.
- The 5-minute versus 1-hour cache price class is Claude Code's behaviour for subagents and top-level sessions; it may change.

## Run 3: through the app, agents only (2026-11-09, `data/bench-last.txt`)

One operator session in the app (default mode), the same five agent tasks (task 5 is landed without a model). All six PRs
merged; every CI run was green at the first push and no change was requested. Agents: developer 6 sessions, 44 requests,
$0.443; reviewer 4 sessions, 28 requests, $0.246; together **$0.689, 72 requests**, against T2's $0.340 and 47.

Do not read it as a regression or an improvement yet:
- The run is contaminated. Task 3's first developer started from a stale worktree (the operator checkout's `origin` was not the
  forge), found no `truncate()`, changed nothing, and was started again after `forge_checkout` was patched mid-run; its requests
  are in the numbers.
- The hook's `merged()` check was broken (the class A path waited out its ceiling), and the relay (see GLOSSARY, pipeline message)
  adds one short request per finished agent. Neither is separated from the rest.
- One run, no spread. A clean run with the fixed environment is needed before the figure is compared with T2.
- Token columns in `bench-last.txt` are sums over requests (each request re-reads the cached context); they are not context sizes.
The operator is not measured: its work is the user's overhead (RULES 32).

## Run 5: through the app, clean environment (2026-11-09, `data/bench-last.txt`)

Run 4 was cancelled after task 2: Claude Code does not fetch `origin/main` before cutting a worktree (the checkout's reflog showed
no fetch), so task 3, which builds on task 2, started without `truncate()`. `before-agent.sh` (a `PreToolUse` hook on the Agent
tool) now puts the forge's `main` into the checkout first (rule 18), and the reviewer's approval waits for the merge.

Run 5 on the recreated sample: tasks 1 to 4 merged (PRs #2 to #5, CI green at the first push, tasks 2 to 4 approved at the first
review), task 3 worked from the merged task 2. **Task 6 did not merge**: the reviewer asked for an end-to-end test of `--top`
through `python -m wordtools` (a good finding), the pipeline's message to the operator carried only the verdict, the operator told
the developer to read the comments on the PR, and the developer, which has no way to the forge, could not. Its finish without a
change started the same review again, three times, at the same head. Agents: developer 5 sessions $0.373, reviewer 6 sessions
$0.393, together $0.766 (79 requests); tasks 1 to 4 alone cost $0.378. The T2 baseline ($0.340 for five tasks, task 6 included) is not comparable until task 6 merges.

Fixed after the run: the request-changes message carries the reviewer's comments (the operator hands them over as they are), and a
developer resumed after a review that changes nothing gets feedback instead of a second review of the same head (rules 12, 21).
The numbers above include that gap.

## Run 6: through the app, with the fixes (2026-11-10, `data/bench-last.txt`)

The same five agent tasks on a recreated sample, one operator session in default mode. **All six PRs merged** (task 5 landed
without a model); every CI run was green at the first push, tasks 2, 3, 4 and 6 were approved at the first review, no change was
requested, task 3 and 6 built on merged code. From PR opened to merged: task 1 (class A) 16 s, the others 35 to 51 s.

| | Run 6 | T2 (baseline) | Change |
|---|---|---|---|
| Agent cost | $0.562 | $0.340 | +65 % |
| Requests | 57 | 47 | +21 % |
| of which developer | $0.340, 35 requests | $0.213, 30 | +60 %, +17 % |
| of which reviewer | $0.222, 22 requests | $0.127, 17 | +75 %, +29 % |
| Cost per request | $0.0099 | $0.0072 | +37 % |

What the run does not say: why it costs more. One run each, no spread. Nine of the 57 requests are probably the relay (one short
request per finished agent, five developers and four reviewers: 57 - 9 = 48, close to T2's 47); the higher cost per request is not
explained and not separated from the relay's own cost. The operator is not measured. The token columns are sums over requests.

## Run 7: environment context and task targets (2026-11-10, `data/bench-last.txt`)

Two changes at once, so the run cannot say which did what: each agent is told its environment before its first prompt (`agent-start.sh`,
a `SubagentStart` hook: its tools read from its own agent file, no shell or git, what the pipeline does after it) and each task names
its target files (`Target:` line, mandatory in `task.sh`). All six PRs merged; the environment context reached all ten agents
(`hook_success` for `SubagentStart` in each transcript); the reviewer's comments reached the developer through the operator (task 4:
one change round, a stale line in `docs/usage.md`, then approved).

| | T2 | Run 6 | Run 7 |
|---|---|---|---|
| Agents, five tasks | $0.340, 47 requests | $0.562, 57 | $0.603, 61 (includes the task 4 change round, about $0.066) |
| Tasks 1, 2, 3, 6 | $0.266 | $0.450 | $0.426 (−5.5 % against run 6) |
| Developer, tasks 1, 2, 3, 6 | | $0.275, 28 requests | $0.238, 21 requests (−13 %, −25 %) |
| Reviewer, tasks 2, 3, 6 | | $0.176 | $0.187 (+7 %) |
| Output tokens, whole run | 11,693 | 30,905 | 32,085 |
| Wasted attempts: Bash refused / globs that found nothing | | 3 / 16 | 0 / 2 |
| First request (developer / reviewer) | 7.7k / 7.2k | 5.4k / 4.3k | 5.4-5.6k / 4.3-4.4k |

What it shows: the context and targets removed the exploration the agents wasted (no Bash attempts, 2 instead of 16 empty globs, a
quarter fewer developer requests) and cost about 100 to 190 tokens of start context. They did not move the cost much, because the cost
is output: the developer writes the same amount of code and the reviewer the same long review (3.4k tokens for task 6 against T2's 1.1k).
Differences between run 6 and run 7 of up to 10 % per agent are within what two runs of the same setup showed (runs 5 and 6); the
−5.5 % is within it. One possible cost of the targets: task 4's developer, whose targets did not include `docs/`, left a line in
`docs/usage.md` stale, and the review asked for it (a hypothesis, one case).

## Run 8: formatter step and a project `CLAUDE.md` without lint, coverage and `make ci-fast` lines (2026-11-10, `data/bench-last.txt`)

All six PRs merged, every CI run green at the first push, tasks 2, 3, 4 and 6 approved at the first review (no change round). From PR
opened to merged: 10 s (task 1) and 39 to 52 s. No quick-check feedback in any agent (none in runs 6 and 7 either, so the formatter has
nothing to show yet).

| Agents, five tasks | T2 | Run 6 | Run 7 | Run 8 |
|---|---|---|---|---|
| Cost | $0.340 | $0.562 | $0.603 (a change round, about $0.066) | **$0.522** |
| Requests | 47 | 57 | 61 | 54 |
| Output tokens | 11.7k | 30.9k | 32.1k | 28.0k |
| of which code, tests, docs (Edit/Write) | 1.5k | 11.0k | 10.0k | 8.9k |
| of which final answers and verdicts | 2.7k | 9.0k | 8.2k | 7.7k |
| Added lines / files, task 6 | 46 / 3 | 98 / 6 | 104 / 6 | 99 / 6 |
| Added lines / files, task 4 | 8 / 3 | 28 / 6 | 38 / 6 | 31 / 6 |

What it shows: run 8 is 7 % below run 6 and 13 % below run 7 in output tokens, which is inside the spread seen between runs of the same
setup. The code the developers write did not shrink: the same number of files and added lines as in runs 6 and 7 (task 6: 99 lines in 6
files against T2's 46 in 3). Removing "coverage must stay at 100 %" and the lint rules from `CLAUDE.md` therefore did not make the
agents write less. The output stays at about 2.4 times T2's; the open candidates are the missing shell (no run-and-patch loop), the
agents reading the whole tree and updating docs and golden files they see, and the length of reviews and final reports.

## Run 9: a one-line developer answer and a strict reviewer verdict (2026-11-10, `data/bench-last.txt`)

`developer.md` now says the final message is exactly one line (the commit subject and PR title); `reviewer.md` fixes the verdict
form (approval: its first line alone; request: one `- <file>: <change>` line per required change, at most 8). All six PRs merged;
task 6 had one change round (below).

| Agents, five tasks | T2 | Run 6 | Run 7 | Run 8 | Run 9 |
|---|---|---|---|---|---|
| Cost | $0.340 | $0.562 | $0.603 | $0.522 | **$0.336** |
| Requests | 47 | 57 | 61 | 54 | 58 (a change round) |
| Output tokens | 11.7k | 30.9k | 32.1k | 28.0k | **15.0k** |
| of which final answers and verdicts | 2.7k | 9.0k | 8.2k | 7.7k | **0.6k** |
| of which code, tests, docs | 1.5k | 11.0k | 10.0k | 8.9k | 7.7k |
| of which reading and other tool calls | 7.5k | 9.9k | 11.9k | 10.3k | 5.4k |
| Final answer, average developer / reviewer | 315 / 273 | | | 562 / 1,230 | **27 / 92** tokens |

What it shows: the cost is back at T2's level (−1 %) with the same number of tasks and a change round included. The final answers
went from 7.7k to 0.6k tokens; the 2.7k of output spent between tool calls halved too (5.4k against 10.3k), plausibly because the
one-line rule also removed the commentary the developers wrote around their calls (not checked). The code the agents write fell
by 14 % only: it is now the largest part of the output. One run each: a difference of 10 % between runs is within the observed spread.

The change round: the reviewer asked for `docs/usage.md` to document `--top`, one line, as the form demands. The task's target
(`src/wordtools/, tests/`) excluded `docs/`, so the developer left it; it is the second time (run 7, task 4) that a docs line outside
the targets was requested in review. The round cost about $0.13 for task 6 (two developer and two reviewer sessions of work).

## Run 10: roles and stages, the environment text per stage (2026-11-11, `data/bench-last.txt`)

`agents.roles` maps each role to a stage; `agent-start.sh` writes the environment text by stage (the reviewer's packet path moved out of
`reviewer.md`); the task texts no longer list `make ci`. All six PRs merged, every CI run green at the first push, task 4 had one
change round, the stage text reached all ten agents (the reviewers' with the packet path). From PR opened to merged: 11 s (task 1),
38 to 80 s (task 4 with its round).

| Agents, five tasks | T2 | Run 8 | Run 9 | Run 10 |
|---|---|---|---|---|
| Cost | $0.340 | $0.522 | $0.336 | $0.501 |
| Requests | 47 | 54 | 58 | 64 |
| Output tokens | 11.7k | 28.0k | 15.0k | 24.6k |
| of which final answers and verdicts | 2.7k | 7.7k | 0.6k | **1.5k** |
| of which code, tests, docs | 1.5k | 8.9k | 7.7k | 10.5k |
| of which reading and other tool calls | 7.5k | 10.3k | 5.4k | 11.2k |
| Change rounds | 0 | 0 | 1 (task 6) | 1 (task 4) |
| Tasks 1, 2, 3 (no round in any) | | $0.225 | $0.134 | $0.202 |

What it shows: the strict forms hold (final answers 1.5k against run 8's 7.7k; the posted review used a relative path), so that gain
is stable. The cost is not back at T2's level as in run 9, because the agents' exploration differs from run to run: run 9's
reviewer of task 2 read the packet and one file (4 requests, $0.024); run 10's listed the whole tree and read five files (7
requests, $0.046), as the reviewers of runs 6 to 8 did. On the same three tasks the cost of run 9 was 40 % below run 10's, with the
same setup apart from the role map and the stage text; so the spread between runs is far larger than 10 %, and run 9 was probably the
low end. The review that asked for changes (task 4): "update the line ... in `docs/usage.md` to also list the new `unique` line",
one correct item with an optional extra line, which the form forbids; the third time (runs 7, 9, 10) a docs line outside the task's
targets was asked for in review.

## Run 11: the operator approves every PR, no reviewer (2026-11-11, `data/bench-last.txt`)

The same five agent tasks as runs 8 to 10; the operator started no reviewer and accepted each class B PR itself with `wf/approve.sh` (replaced since by `wf/waive.sh`, which waives the request and leaves the merge to the normal rules)
(an approval as `operator`, then its own merge once CI is green). All six PRs merged, CI green at the first push, no change round.

| | T2 developers | Run 9 | Run 10 | Run 11 |
|---|---|---|---|---|
| Developers, five tasks | $0.213, 30 requests | $0.212, 33 | $0.277, 33 | **$0.244, 26** |
| Reviewers | $0.127, 17 | $0.123, 25 | $0.224, 31 | none |
| Agents in total | $0.340 | $0.336 | $0.501 | **$0.244** |
| PR opened to merged | | | 38 to 80 s | 10 s (task 1), 19 to 30 s |

What it shows: the developers cost the same as in T2 and in the better of the earlier runs ($0.24 against $0.21 to $0.28, inside the spread
between runs); the whole agent cost without the reviewers is 28 % below T2's total. A class B PR is merged 20 to 50 s sooner.

What is lost: the quality check. In the runs with a reviewer, three of the change requests (runs 7, 9, 10) were the same one: a docs line
the task's targets did not name. Here nobody asked, and `docs/usage.md` on `main` still reads "The command line reads stdin and prints
`lines`, `words` and `slug`." after `unique`, `--top` and `truncate()` were added. The code and its tests were not reviewed at all (CI
runs them, at 100 % coverage). The saving is real and so is the unreviewed result; which one a project wants is a policy, not a
measurement.
