# Working on FlowForge

For the Claude instance that develops it: [CLAUDE.md](../CLAUDE.md) says how to work, these are the references. The user's documentation is [../README.md](../README.md) and [../docs/](../docs/).

| File | What it gives |
|---|---|
| [GLOSSARY.md](GLOSSARY.md) | Every term, defined once |
| [COMPONENTS.md](COMPONENTS.md) | What exists and what each part does (the stack, `wf/`, the template) |
| [RULES.md](RULES.md) | The rules and what enforces each |
| [packaging.md](packaging.md) | The layers, the profiles (`ci`, `agents`), the packages, the release |
| [phase2.md](phase2.md) | The design record: flow, checks, why it is built this way, limits |
| [findings.md](findings.md) | What the forge does and does not enforce; the ontology spike |
| `architecture.dsl` | Hand-written Structurizr model of the current state |
| `data/` | The last result table of each check |

## Run the lab

```
make image                 # build localhost/wf-tools:dev (job image)
make up                    # Forgejo :3100, runner; with notify: true (host-forgejo.yml) also Mailpit :8025 (SMTP :1025) and the webhook stub :3101
make bootstrap seed        # accounts, repos, protection, hooks (idempotent), then the 6 benchmark tasks
make env-check             # pass/fail table; `wf/env-check.sh quick` skips the PR scenarios (8 s)
make check | regress       # quick check (8 s) | env-check plus phase2-check all (about 18 minutes)
make gc                    # CI job containers that never ran, old hook state
wf/forgejo.sh down|reset   # reset deletes the volume and the state folder
```

The stack stops on reboot: `wf/forgejo.sh up`. Mailpit also needs `docker.io/axllent/mailpit` pulled once. Secrets (`~/.local/state/wf/run/<user>.env|hdr`, mode 600, outside every project) are never printed; `wf/forgejo.sh api [--as USER] METHOD PATH [JSON]` and `git [--as USER] ...` use them.
