# Benchmark

Six tasks on a small sample project, the same model (`claude-sonnet-5-5`), a freshly made project for every run, one operator session in the Claude Code app in default permission mode.
Only the agents (developer and reviewer) are measured; the operator's own cost depends on how it works and is not. Cost is the tokens of the agents' transcripts times the prices in
[data/benchmarks.xml](data/benchmarks.xml); the raw table of each run is in `data/bench-*.txt`. "Five tasks" are all but task 5.

| Task | Class | Agent cost | Requests | Review |
|---|---|---|---|---|
| 1 README typo | A | $0.027 | 4 | none |
| 2 `truncate` | B | $0.061 | 8 | approved |
| 3 word boundary | B | $0.074 | 9 | approved |
| 4 unique words | B | $0.074 | 11 | approved |
| 5 CI timeout | C | $0 (the operator lands it) | 0 | none |
| 6 `--top N` | B | $0.104 | 15 | approved |
| **Total** | | **$0.340** | **47** | |

## Subagents and a hook against a script

| Five tasks | Scripted launcher (one `claude -p` session per role) | Subagents and the pipeline hook (FlowForge) | Change |
|---|---|---|---|
| Cost | $0.480 | $0.340 | -29 % |
| Model requests | 85 | 47 | -45 % |
| Operator touches, six tasks | 16 | 6 | -63 % |

Every task merged in both, every CI run green at the first push. 77 % of the $0.14 saving is the cheaper cache-write price Claude Code gives subagents; the work saving is the hook taking the forge steps away from the developer (45 % fewer requests).

## Runs through the app

| Run | Setup | Agents, five tasks | Requests | Change rounds |
|---|---|---|---|---|
| 9 | developer's final answer is one line, strict verdict form | $0.336 | 58 | 1 |
| 10 | roles and stages, environment text per stage | $0.501 | 64 | 1 |
| 11 | the operator accepts every PR itself, no reviewer | $0.244 | 26 | 0 |
| 12 | the pipeline starts an independent reviewer | $0.315 | 35 | 0 |

All tasks merged in every run. Runs 3 to 8 were development runs ($0.52 to $0.77) that found the defects fixed since.

- **The strict final-answer forms are a stable gain**: final answers and verdicts fell from 7.7k output tokens (run 8) to 0.6k to 1.5k.
- **The rest of the cost is the agents' exploration and varies**: the same three tasks cost 40 % less in run 9 than in run 10 with the same setup, so a difference under that is noise.
- **No reviewer (run 11)** costs the same as the developers alone and merges 20 to 50 s sooner, but nobody checks the code or the docs. Whether to review is the project's policy (`policy` in `.claude/wf.json`), not a measurement.
- **The independent reviewer (run 12)** cost $0.095 for four reviews (16 requests), the developers $0.221 (19 requests); the whole run took 15 minutes. One run: it shows the design works, not that it is cheaper.

## Developer with the smallest-change rules (`pt-developer`), runs 13 to 16

Two runs of each arm on the same tasks, alternating. The `pt-developer` role is the developer with the [ponytail](https://github.com/DietrichGebert/ponytail) rules (MIT).

| Five tasks, mean (runs) | pt-developer (13, 15) | developer (14, 16) | Change |
|---|---|---|---|
| Lines added | 126.5 (115, 138) | 218 (218, 218) | -42 % |
| Developer output tokens | 9,776 (6,807, 12,744) | 14,321 (13,142, 15,500) | -32 % |
| Developer cache write tokens | 33,646 | 35,187 | -4 % |
| Agents' cost | $0.276 ($0.234, $0.318) | $0.345 ($0.348, $0.342) | -20 % |
| Change rounds | 0 of 2 runs | 1 of 2 runs | |

The lines are the clear result: on tasks 2, 3, 4 and 6 both `pt-developer` runs are below both developer runs. The cost saving is output only and within the spread between runs. Quality is not shown: every review ended in approval, but the code of the `pt-developer` runs was not read.

## Operator policy, live

A session in a mounted project, tasks made with `task.sh`, the policy changed between phases: `follow=always`, then `strict`, then `review=risk`. Five tasks, all merged by the forge; the operator used `approve.sh` once. Not exercised: `follow=never`, `review=none`, taking over with `waive.sh` in default mode.

## What the data cannot say

- One run per setup (two per arm in runs 13 to 16), and a spread above 10 %: small differences are noise.
- The operator's cost, a red CI loop and a second review round are only partly in the runs.
- The 5-minute against 1-hour cache price is Claude Code's behaviour and may change.
