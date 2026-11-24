# Review of the benchmark runs

Terms: [GLOSSARY.md](GLOSSARY.md). Data per agent: [data/benchmarks.xml](data/benchmarks.xml); the last run: `data/bench-last.txt`; runs 13 to 16: `data/bench-13-pt.txt`, `bench-14-dev.txt`, `bench-15-pt.txt`, `bench-16-dev.txt`.

## What was tested

The same six tasks (README typo A, `truncate` B, word boundary B, unique words B, CI timeout C, `--top N` B), the same model (`claude-sonnet-5-5`), on a freshly
recreated `sample-app`. The operator is not measured; what is compared is the agents: the developer and the reviewer.

| | T1 Scripted launcher | T2 Native baseline |
|---|---|---|
| How agents are started | A script: one command per developer session, reviewer session, merge | The operator hands the task to subagents (Agent tool) |
| Agent runs as | Its own top-level session in a fresh clone | A subagent in its own worktree |
| Forge steps (task, push, PR, CI wait, review post) | The agent runs them with `forge` verbs | A hook runs them when the agent finishes |
| Status | Superseded: it proved the isolation works | Current: the baseline a dispatcher has to beat |

## T1 against T2 (agents only, tasks 1, 2, 3, 4, 6)

| | T1 | T2 | Change |
|---|---|---|---|
| Cost | $0.480 | $0.340 | −29 % |
| Model requests | 85 | 47 | −45 % |
| of which developer | $0.348, 63 requests | $0.213, 30 requests | −39 % |
| of which reviewer | $0.132, 22 requests | $0.127, 17 requests | −4 % |
| Output tokens | 14.7k | 11.7k | −21 % |
| Operator touches (six tasks) | 16 | 6 | −63 % |

Every task merged in both, every CI run green at the first push, no change requested. 77 % of the $0.14 saving is the cheaper price class Claude Code gives
subagents (5-minute cache writes at $2.50 per million against $4.00 for a top-level session), not less work; the work saving is the 45 % fewer requests: the
hook took the forge steps away from the developer. At equal cache-write prices T2's agents would cost $0.448, 7 % below T1.

Where an agent's cost goes (T2): output is 29 % (reviewer) to 38 % (developer) of the cost, new cache writes 49 % to 60 %, cache reads 11 % to 14 %; the
final answers are 20 % to 30 % of the output. Read-only requests are at most 13 % of the developer's cost, so showing the code in the prompt would save little.

## Runs through the app (operator session in default mode, agents only)

| Run | Change | Outcome | Agents, five tasks |
|---|---|---|---|
| 3 | first run through the app | contaminated: a stale worktree, a broken `merged()` check, the relay's extra request | $0.689, 72 requests |
| 4 | | cancelled after task 2: Claude Code does not fetch `origin/main` before cutting a worktree | |
| 5 | clean environment | task 6 did not merge: the review's comments did not reach the developer | $0.766, 79 (tasks 1 to 4: $0.378) |
| 6 | `before-agent.sh` fetches `main`; comments travel with the message | all six merged, no change round | $0.562, 57 |
| 7 | environment context for each agent, mandatory task targets | all merged; fewer wasted calls (16 empty globs to 2, no Bash attempts); one change round | $0.603, 61 |
| 8 | formatter step; `CLAUDE.md` without lint and coverage lines | all merged, no change round | $0.522, 54 |
| 9 | the developer's final answer is one line, the verdict form is strict | all merged, one change round | **$0.336**, 58 |
| 10 | roles and stages, the environment text per stage | all merged, one change round | $0.501, 64 |
| 11 | the operator accepts every PR itself, no reviewer | all merged, no change round; the developers alone | $0.244, 26 |
| 12 | the pipeline starts the reviewer itself (independent reviewer), default policy | all merged, no change round; the operator used only the Agent tool (5 times) and `status.sh --wait` (5 times) | **$0.315**, 35 |
| 13 | pt-developer arm | all merged, no change round | $0.234, 36 |
| 14 | developer arm | all merged, one change round (task 6) | $0.348, 45 |
| 15 | pt-developer arm | all merged, no change round | $0.318, 37 |
| 16 | developer arm | all merged, no change round | $0.342, 38 |

T2 baseline: $0.340, 47 requests. What the runs show:

- **The strict final-answer forms are a stable gain.** Final answers and verdicts fell from 7.7k output tokens (run 8) to 1.5k (run 10) and 0.6k (run 9).
- **The rest of the cost varies with the agents' exploration**: run 9's reviewer of task 2 read the packet and one file ($0.024), run 10's listed the whole tree and
  read five files ($0.046). On the same three tasks run 9 cost 40 % less than run 10 with the same setup, so the spread between runs is far above 10 % and a
  difference of that size is noise. The code the agents write did not shrink between runs 6 and 8 (task 6: 99 lines in 6 files against T2's 46 in 3).
- **The environment context and the task targets removed wasted exploration** (run 7) but did not move the cost much, because the cost is output.
- **Without a reviewer (run 11)** the developers cost the same as in T2 and a class B PR merges 20 to 50 s sooner, but nobody checked the code or the docs
  (`docs/usage.md` stayed stale). Which one a project wants is a policy, not a measurement; it became the operator policy (`policy` in `.claude/wf.json`).
- **The independent reviewer (run 12)** cost $0.095 for four reviews (16 requests); the developers $0.221 (19 requests). A headless reviewer is a top-level session, so its cache writes
  are at the 1-hour price: 17k tokens, $0.068 of its $0.095 (about $0.026 more than at the 5-minute price of a subagent). The whole run took 15 minutes, one operator
  call per agent and one `status.sh --wait` per task. One run, and the spread between runs is large: the figure shows the design works, not that it is cheaper.
- **A reviewer asks for a docs line the task's targets did not name** (runs 7, 9, 10, and again in a live run). It is a property of the benchmark tasks, whose
  targets exclude `docs/`, not of the workflow.

## The pt-developer arm (runs 13 to 16, 2026-11-24)

Two runs of each arm on the same project, tasks and model, alternating, each on a freshly prepared project (`bench.sh prepare`, with `--pt` for the pt-developer arm). The
pt-developer arm differs in one thing: the developer's agent file carries the ponytail rules (the smallest complete change). The developer columns count the developer agents only.

| | pt-developer (runs 13, 15) | developer (runs 14, 16) | pt-developer against developer |
|---|---|---|---|
| Lines added, five tasks, mean | 126.5 (115, 138) | 218 (218, 218) | -42 % |
| Developer output tokens, mean | 9,776 (6,807, 12,744) | 14,321 (13,142, 15,500) | -32 % |
| Developer 5-minute cache write tokens, mean | 33,646 (27,038, 40,253) | 35,187 (33,910, 36,464) | -4 % |
| Developer cost, mean | $0.197 ($0.150, $0.244) | $0.247 ($0.232, $0.262) | -20 % |
| Agents, five tasks, mean | $0.276 ($0.234, $0.318) | $0.345 ($0.348, $0.342) | -20 % |
| Change rounds | 0 of 2 runs | 1 of 2 runs (run 14, task 6) | |

- **The lines are the clear result.** On tasks 2, 3, 4 and 6 (lines added) both pt-developer runs are below both developer runs: 32 and 31 against 44 and 44; 29 and 33 against 58 and 53; 14 and 23 against 29 and 34; 39 and 50 against 86 and 86.
- **Output tokens** are lower, but the pt-developer arm's own two runs are as far apart (6,807 and 12,744) as the gap between the arms; the highest pt-developer run (12,744) is just below the lowest developer run (13,142).
- **Cache writes did not move** (-4 %, ranges overlap), so the cost saving is output only, and it is within the spread between runs (the ranges of developer cost overlap). The ponytail author's figures, from their own benchmark, are -53 % lines, -45 % output tokens and -26 % cost.
- **Quality is not shown.** All 20 task merges went through and every review ended in approval (one after a change round, in the developer arm). A smaller change could carry thinner tests; the code of the pt-developer runs was not read, only the reviews.
- A first attempt of run 13 was a second operator session on a project that run 13 had already finished: it opened no PR and is not counted.

## Live runs of the operator policy (2026-11-12)

Not a benchmark: an operator session in default mode in a mounted project, tasks created with `task.sh`, the policy changed with `apply.sh` between phases.
The first run (the session was in auto mode by mistake) showed two defects in the hand-back model: the relay marker swallowed the next finish of a resumed developer
(its fix never shipped), and the hook's word never reached the operator (it ran `status.sh` instead); commit subjects and PR titles were "task 1" because the final
text was empty. The relay was replaced by notes and `status.sh --wait`, the hand-back message is read from the transcript. The second run, after the fix, in default mode:

| Phase | Policy | Result |
|---|---|---|
| 1 | `follow=always`, `review=exception` | task 1 (class B): `review:agent` set by `task.sh`, a change round, then approved and merged; task 2 (class A): no label, no review |
| 2 | `follow=strict` | task 3 (a docstring wording): the operator passed `--no-review`, merged on green CI; task 4 (`reverse_words`): reviewed |
| 3 | `review=risk` | task 5 (`slugify`): `--high-risk`, so both labels; the reviewer approved, the pipeline said it still waited for the operator, `approve.sh` released it |

Five tasks, all merged by `bot-merge`; the operator used `approve.sh` once and no tool that merges. Not exercised: `follow=never`, `review=none`, the exception takeover
with `waive.sh` in default mode, feedback after a hand-back.

## What the data cannot say

- One run per setup (two per arm in runs 13 to 16), a spread above 10 %: small differences are noise.
- The operator's own cost is not measured (it depends on how the operator works).
- The cost of a red CI loop or a second review round is only partly in the runs.
- The 5-minute against 1-hour cache price class is Claude Code's behaviour and may change.
