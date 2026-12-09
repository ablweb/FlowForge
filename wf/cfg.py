#!/usr/bin/env python3
"""Read wf/wf.yml, and a project's .claude/wf.json, for the shell scripts.

usage: cfg.py json | get <dot.path> | classify [path...]
       | project-config OWNER/APP OWNER/TASKS IMAGE FULL FAST [FORMAT [MODEL [COMPONENTS_JSON [HOST [PROFILE [FORGE_URL]]]]]]]    the first .claude/wf.json of a project, from the defaults
       | codeowners [PROJECT_DIR] | protected [PROJECT_DIR] | claude-project [PROJECT_DIR] | ci-file PROJECT_DIR | ci-path PROJECT_DIR | check PROJECT_DIR
       | toolchain DIR | readers DIR      the language pack of a folder (name|full|fast|image), the packs whose reader reads a language of the project
Without PROJECT_DIR the renders use the defaults of wf.yml (risk, agents); with it, the project's own .claude/wf.json.
"""
import importlib.util
import json
import os
import pathlib
import re
import sys

import yaml

HERE = pathlib.Path(__file__).resolve().parent
def merged(a, b):   # b's keys added to a's, key by key
    return {k: merged(a[k], b[k]) if isinstance(a.get(k), dict) and isinstance(b.get(k), dict) else b.get(k, a.get(k)) for k in [*a, *(k for k in b if k not in a)]}
CFG = {}
for _f in ("wf.yml", "host-forgejo.yml", "lab.yml"):   # the defaults of every project, the Forgejo host's rules, then the lab's stack (a package has none)
    if (HERE / _f).is_file():
        CFG = merged(CFG, yaml.safe_load((HERE / _f).read_text()))
TEMPLATE = HERE.parent / "template"
PACKS = pathlib.Path(os.environ.get("WF_PACKS") or HERE.parent / "packs")   # the language packs (packs/<name>/detect.py, reader.py): the optional part; nothing outside it names a language
sys.dont_write_bytecode = True
HOOKS = TEMPLATE / ".claude" / "hooks"   # the template's pipeline scripts; paths.py classifies for both
sys.path.insert(0, str(HOOKS))
from paths import glob_to_regex  # noqa: E402
import paths  # noqa: E402


LAYERS = json.loads((HERE / "layers.json").read_text())   # what each layer ships (the packages are built from it; mount and repair copy the template files of a package)
PROFILES = ("ci", "agents")   # what a project records in .claude/wf.json; a package is named like the profile it installs (ci, agents) or holds more of the agents (full)


def package_profile():
    """The package this tool kit is (ci, agents, full): the file PACKAGE at its root; a repository checkout holds everything (full); WF_PACKAGE overrides, for the checks."""
    if os.environ.get("WF_PACKAGE"):
        return os.environ["WF_PACKAGE"]
    f = HERE.parent / "PACKAGE"
    for line in f.read_text().splitlines() if f.is_file() else []:
        if line.startswith("package="):
            return line.split("=", 1)[1].strip()
    return "full"


def template_files(package="full", host="forgejo"):
    """The template files (relative to template/) a package installs for a host: the layers of the package and the host's."""
    out = []
    for layer in [l for l in LAYERS["packages"][package] if not l.startswith("host-")] + ["host-" + host]:
        out += LAYERS[layer].get("template", [])
    return out


def profile_of(p):
    return p.get("profile", "agents")


def project(directory=None):
    """The rules a render uses: the project's .claude/wf.json, or the defaults of wf.yml."""
    if directory:
        return json.loads((pathlib.Path(directory) / ".claude" / "wf.json").read_text())
    return {"risk": CFG["risk"], "agents": CFG["agents"]}


HOSTS = ("forgejo", "github")


def ci_path(p):
    """Where the CI file of a project is: the workflow folder of its forge host."""
    return (".github" if (p.get("forge") or {}).get("host") == "github" else ".forgejo") + "/workflows/ci.yml"


def project_config(app, tasks, image, full, fast, fmt="", model="", components="", host="forgejo", profile="agents", base=""):
    """A project's first .claude/wf.json: forge address and repositories, its CI, and the default risk and agent classes. The
    project owns it from then on (wf/apply.sh changes it). No secret, no machine path. COMPONENTS is a JSON list of {name, path, image,
    full, fast[, format]}: the project's CI per folder (see ci_components)."""
    forge = ({"host": "github", "base": "https://github.com"} if host == "github" else {"host": "forgejo", "base": base}) | {"email_domain": CFG["forgejo"]["email_domain"]}
    ci = {"image": image, "full": full, "fast": fast, **({"format": fmt} if fmt else {}), **({"model": model} if model and profile == "agents" else {}),
          **({"components": json.loads(components)} if components else {})}
    if profile == "ci":   # the CI and the risk classes alone: no agents, no policy, no tasks repository
        return json.dumps({"profile": "ci", "forge": forge, "app": app, "ci": ci, "risk": CFG["risk"]}, indent=2)
    return json.dumps({"forge": forge, "app": app, "tasks": tasks, "ci": ci, "risk": CFG["risk"], "policy": CFG["policy"],
                       "agents": {"classes": CFG["agents"]["classes"], "roles": CFG["agents"]["roles"]}}, indent=2)


def packs():
    """The installed language packs, by name: modules with MARKERS (the files that show the language), IMAGE and commands(dir) -> (full, fast)."""
    found = []
    for f in sorted(PACKS.glob("*/detect.py")):
        spec = importlib.util.spec_from_file_location("wf_pack_" + f.parent.name, f)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        mod.NAME = f.parent.name
        found.append(mod)
    return found


def toolchain(directory):
    """The first pack (by name) whose marker file is in the folder, as name|full|fast|image; nothing when none."""
    d = pathlib.Path(directory)
    for m in packs():
        if any((d / x).is_file() for x in m.MARKERS):
            full, fast = m.commands(d)
            return f"{m.NAME}|{full}|{fast}|{m.IMAGE}"
    return ""


def readers(directory):
    """The names of the packs whose model reader (packs/<name>/reader.py) reads a language the project has files in (tests and all: a reader is cheap)."""
    mods = {}
    for m in packs():
        f = PACKS / m.NAME / "reader.py"
        if f.is_file():
            spec = importlib.util.spec_from_file_location("wf_reader_" + m.NAME, f)
            mods[m.NAME] = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mods[m.NAME])
    skip = {x for r in mods.values() for x in r.SKIP}
    exts = {}
    for d, dirs, files in os.walk(directory):
        dirs[:] = [x for x in dirs if not x.startswith(".") and x not in skip]
        exts.update(dict.fromkeys(pathlib.Path(f).suffix for f in files))
    return [name for name, r in mods.items() if set(r.LANG) & set(exts)]


def ci_components(p):
    """The project's CI units as [{name, path, image, full, fast, format}]: ci.components of .claude/wf.json, each taking what it does not
    set from ci itself; a project without the list has one unit, named ci, at the root."""
    ci = p.get("ci") or {}
    units = ci.get("components") or [{"name": "ci", "path": "."}]
    return [{"format": "", **{k: ci.get(k, "") for k in ("image", "full", "fast")}, **u} for u in units]


def ci_file(p):
    """The CI file of a project, from the template: one job when the project has no components; else one job per component, in its
    own image and folder, and the job `ci` (the status the forge requires) that needs them all. A skipped required job counts as a pass on the forge
    (measured: a red component then merged), so `ci` runs always and tests the result of every component."""
    github = (p.get("forge") or {}).get("host") == "github"
    head, _, job = (TEMPLATE / ci_path(p)).read_text().partition("jobs:\n  ci:\n")
    ci = p["ci"]
    if not ci.get("components"):
        return head + "jobs:\n  ci:\n" + job.replace("@IMAGE@", ci["image"], 1).replace("@CI@", ci["full"], 1)
    units = ci_components(p)
    jobs = ""
    for u in units:
        run = "      - run: " + json.dumps(u["full"]) + ("" if u["path"] == "." else "\n        working-directory: " + u["path"])
        jobs += f"  {u['name']}:\n" + job.replace("@IMAGE@", u["image"], 1).replace("      - run: @CI@", run, 1)
    ok = " && ".join(f'test "${{{{ needs.{u["name"]}.result }}}}" = success' for u in units)
    runner = "    runs-on: ubuntu-latest\n" if github else f"    runs-on: docker\n    container:\n      image: {ci['image']}\n"   # on GitHub the totalling job needs no image
    return head + "jobs:\n" + jobs + f"  ci:\n    needs: [{', '.join(u['name'] for u in units)}]\n    if: ${{{{ always() }}}}\n{runner}    steps:\n      - run: {ok}\n"


STAGES = ("implement", "review", "report")
POLICY = {"follow": ("never", "non-trivial", "strict", "always"), "review": ("none", "exception", "risk", "both")}


def shell_roles(p):
    """The roles a project marks `shell: true`: their subagents have a Bash tool, confined to the jail by .claude/hooks/agent-bash.sh."""
    return sorted(n for n, spec in ((p.get("agents") or {}).get("roles") or {}).items() if isinstance(spec, dict) and spec.get("shell") is True)


def roles_of(p):
    """The roles of a project as {name: (stage, classes or None)}."""
    out = {}
    for name, spec in ((p.get("agents") or {}).get("roles") or {}).items():
        out[name] = (spec, None) if isinstance(spec, str) else (spec.get("stage"), spec.get("classes"))
    return out


def agent_tools(directory, name):
    """The `tools:` of .claude/agents/<name>.md as a list; None when the file or the line is missing."""
    f = pathlib.Path(directory) / ".claude" / "agents" / f"{name}.md"
    if not f.is_file():
        return None
    for line in f.read_text().split("---")[1].splitlines():
        if line.startswith("tools:"):
            return [t.strip() for t in line[6:].split(",") if t.strip()]
    return None


def check(p, directory=None):
    """What is wrong with a project's rules, as a list of messages (empty when they can be applied). With the project's
    directory the roles are checked against their agent files too."""
    risk, errors = p.get("risk") or {}, []
    if (p.get("forge") or {}).get("host", "forgejo") not in HOSTS:
        errors.append(f"forge.host must be one of {', '.join(HOSTS)}")
    for cls in ("A", "B", "C"):
        paths_ = (risk.get(cls) or {}).get("paths")
        if not isinstance(paths_, list) or not all(isinstance(g, str) and g for g in paths_):
            errors.append(f"risk.{cls}.paths must be a list of globs")
    if profile_of(p) not in PROFILES:
        errors.append(f"profile must be one of {', '.join(PROFILES)}")
    if profile_of(p) == "ci":   # no agents here: their rules, policy and roles are not checked, and have no meaning
        return errors or _check_ci_and_class_c(p)
    for key, allowed in POLICY.items():
        value = (p.get("policy") or {}).get(key)
        if value is not None and value not in allowed:
            errors.append(f"policy.{key} must be one of {', '.join(allowed)}")
    if not roles_of(p):
        errors.append("agents.roles is missing: name the project's roles (the agent files and their stages, see wf.yml)")
    zone = (p.get("agents") or {}).get("classes")
    if not isinstance(zone, list) or not set(zone) <= set(risk) - {"C"}:
        errors.append("agents.classes must name risk classes other than C (class C is infrastructure, never the agents')")
    for name, (stage, classes) in roles_of(p).items():
        if stage not in STAGES:
            errors.append(f"role {name}: stage must be one of {', '.join(STAGES)}")
        if classes is not None and (not isinstance(classes, list) or "C" in classes or not set(classes) <= set(risk)):
            errors.append(f"role {name}: classes must be risk classes other than C")
        spec = (((p.get("agents") or {}).get("roles") or {}).get(name) or {})
        start = spec.get("start") if isinstance(spec, dict) else None
        if isinstance(spec, dict) and "shell" in spec and (not isinstance(spec["shell"], bool) or (spec["shell"] and stage != "implement")):
            errors.append(f"role {name}: shell is true or false, and belongs to a role that serves implement")
        shell = name in shell_roles(p)
        if start is not None and (stage != "review" or start not in ("pipeline", "operator")):
            errors.append(f"role {name}: start (pipeline | operator) belongs to a role that serves review")
        tools = agent_tools(directory, name) if directory else None
        if directory and tools is None:
            errors.append(f"role {name}: no .claude/agents/{name}.md with a tools line")
        elif tools is not None:
            if ("Bash" in tools) != shell:
                errors.append(f"role {name}: {'Bash is in its file but wf.json does not say shell: true (nothing would confine it)' if 'Bash' in tools else 'it is marked shell but its file has no Bash tool'}")
            edits = bool({"Edit", "Write"} & set(tools))
            if stage == "implement" and not edits:
                errors.append(f"role {name} serves implement but has neither Edit nor Write: it would ship nothing")
            if stage in ("review", "report") and edits:
                errors.append(f"role {name} serves {stage} but can edit files: nothing it changes would be shipped")
    return errors + _check_ci_and_class_c(p, bool(errors))


def _check_ci_and_class_c(p, other_errors=False):
    errors = []
    comps = (p.get("ci") or {}).get("components") or []
    if not isinstance(comps, list) or not all(isinstance(u, dict) for u in comps):
        errors.append("ci.components must be a list of {name, path, image, full, fast}")
    else:
        seen = set()
        for u, m in zip(comps, ci_components(p) if comps else []):
            name, path = u.get("name"), u.get("path")
            if not isinstance(name, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", name) or name == "ci" or name in seen:
                errors.append(f"ci.components: name {name!r} must be lowercase letters, digits, - or _, unique, and not 'ci' (the job the forge requires)")
            seen.add(name)
            if not isinstance(path, str) or not re.fullmatch(r"\.|[A-Za-z0-9_][A-Za-z0-9._/-]*", path) or ".." in path.split("/"):
                errors.append(f"ci.components {name}: path must be a folder of the project (letters, digits, . _ - /)")
            if not all(isinstance(m[k], str) and m[k] for k in ("image", "full", "fast")):
                errors.append(f"ci.components {name}: image, full and fast must be set (here or in ci)")
    if not errors and not other_errors:
        try:
            class_c_paths(p)
        except SystemExit as e:
            errors.append(str(e))
    return errors


def codeowners(p):
    """CODEOWNERS of a project. Forgejo: each line is a Go regex followed by owners. GitHub: gitignore-style paths anchored at the root; the
    operator is the owner of the repository (its GitHub login), whose approval the ruleset's code owner review waits for."""
    github = (p.get("forge") or {}).get("host") == "github"
    owner = (p.get("app") or "/").split("/")[0]
    lines = ["# Generated from the risk classes of .claude/wf.json (wf/apply.sh). Do not edit by hand.",
             "# GitHub flavour: paths from the root, owners are logins." if github else "# Forgejo flavour: each line is a Go regex followed by owners.", ""]
    for cls, spec in p["risk"].items():
        if not spec.get("approver"):
            continue
        who = owner if github and spec["approver"] == "operator" else spec["approver"]
        lines.append(f"# class {cls}: {spec.get('description', '')}")
        lines += [f"/{g.lstrip('/')} @{who}" if github else f"{glob_to_regex(g)} @{who}" for g in spec["paths"]]
        lines.append("")
    return "\n".join(lines)


def protected(p):
    """The forge's protected_file_patterns: the class C globs (only operator's force-merge lands them)."""
    return ";".join(p["risk"]["C"]["paths"])


def class_c_paths(p):
    """Class C globs as plain paths (a dir for 'x/**', a file otherwise); other glob shapes are not supported here."""
    out = []
    for g in p["risk"]["C"]["paths"]:
        base = g[:-3] if g.endswith("/**") else g
        if any(ch in base for ch in "*?["):
            raise SystemExit(f"class C glob not supported for deny rules: {g}")
        out.append((base, g.endswith("/**")))
    return out


# The class C entries of .claude/ ('.claude/**'). worktrees/ and wf/ (review packets) are not among them: Claude Code puts the
# subagent worktrees in .claude/worktrees/<name>, where the developer must write, and the reviewer reads the packets.
CLAUDE_OWN = [("settings.json", False), ("settings.local.json", False), ("wf.json", False), ("agents", True), ("hooks", True),
              ("skills", True), ("commands", True), ("rules", True), ("output-styles", True)]


def class_c_entries(p):
    """class C as (path, is_dir) for deny rules, with '.claude/**' expanded to the entries of .claude/ that are ours."""
    out = []
    for base, is_dir in class_c_paths(p):
        out += [(f"{base}/{e}", d) for e, d in CLAUDE_OWN] if base == ".claude" else [(base, is_dir)]
    return out


# Where a rule may match: the operator's checkout and every subagent worktree. The pipeline hook writes the review packets
# into REVIEW_DIR (agents read them, nobody but the hook writes there).
ROOTS = ["", ".claude/worktrees/*/"]
REVIEW_DIR = ".claude/wf/review"


def zone_rules(p):
    """The agent zone as (allow, deny) permission rules. Outside the working directories Claude Code refuses what no rule allows
    (dontAsk); inside them (the checkout, the worktrees) it allows reads by default, so infrastructure is denied by name: Read and
    Edit of every class C path and of .git, in the checkout and in every worktree (where all of .claude/ is denied; in the checkout
    only our entries of it, since the worktrees and the review packets live there). Deny wins over allow, in every mode."""
    globs = [g for c in p["agents"]["classes"] for g in p["risk"][c]["paths"]]
    allow = [f"{t}(/{r}{g})" for t in ("Read", "Edit") for r in ROOTS for g in globs]
    allow += [f"Read(/{r}{g[:-3]})" for r in ROOTS for g in globs if g.endswith("/**")]
    allow += [f"Read(/{REVIEW_DIR}/**)"]
    infra = {"": class_c_entries(p) + [(".git", True)],
             ROOTS[1]: class_c_paths(p) + [(".git", False)]}   # a worktree's .git is a file pointing to the shared repository
    deny = [f"{t}(/{r}{q}/**)" if d else f"{t}(/{r}{q})" for t in ("Read", "Edit") for r, ps in infra.items() for q, d in ps]
    return allow, deny


def claude_project(p):
    """.claude/settings.json of a project: the agent zone (zone_rules) and the SubagentStop hook that starts the pipeline when a
    subagent finishes. The only restriction mechanism is Claude Code's permissions; no sandbox (agents have no shell, and the
    operator's shell must reach the forge to land class C changes). It holds no machine path."""
    allow, deny = zone_rules(p)
    # the pipeline lives in the project (.claude/hooks); a missing hook is the operator's problem: tell the operator, let the agent stop
    cmd = '[ -x "$CLAUDE_PROJECT_DIR/.claude/hooks/agent-done.sh" ] && exec "$CLAUDE_PROJECT_DIR/.claude/hooks/agent-done.sh" || echo \'{"systemMessage": "pipeline not started: .claude/hooks/agent-done.sh is missing, run wf/mount.sh"}\''
    before = '[ -x "$CLAUDE_PROJECT_DIR/.claude/hooks/before-agent.sh" ] && exec "$CLAUDE_PROJECT_DIR/.claude/hooks/before-agent.sh" || true'
    start = '[ -x "$CLAUDE_PROJECT_DIR/.claude/hooks/agent-start.sh" ] && exec "$CLAUDE_PROJECT_DIR/.claude/hooks/agent-start.sh" || true'
    hook = {"type": "command", "command": cmd, "timeout": 360}   # the hook ends by itself within 240 s (WAIT in agent-done.sh); this only kills a hung one
    settings = {
        "autoMemoryEnabled": False,
        "permissions": {"deny": deny, "allow": allow},   # an agent (permissionMode dontAsk) gets nothing else
        "hooks": {"SubagentStop": [{"hooks": [hook]}],
                  "SubagentStart": [{"matcher": "|".join(sorted(roles_of(p))), "hooks": [{"type": "command", "command": start, "timeout": 10}]}],   # the agent's environment, from its own file
                  "PreToolUse": [{"matcher": "Agent", "hooks": [{"type": "command", "command": before, "timeout": 60}]}]},   # main into the checkout before a worktree is cut
    }
    if shell_roles(p):   # the shell of a subagent runs in the jail, or not at all (see agent-bash.sh)
        bash = '[ -x "$CLAUDE_PROJECT_DIR/.claude/hooks/agent-bash.sh" ] && exec "$CLAUDE_PROJECT_DIR/.claude/hooks/agent-bash.sh" || true'
        settings["hooks"]["PreToolUse"].append({"matcher": "Bash", "hooks": [{"type": "command", "command": bash, "timeout": 10}]})
    return json.dumps(settings, indent=2)


def main(argv):
    cmd = argv[1] if len(argv) > 1 else ""
    arg = argv[2] if len(argv) > 2 else None
    if cmd == "json":
        print(json.dumps(CFG))
    elif cmd == "get":
        node = CFG
        for part in argv[2].split("."):
            node = node[part]
        print(node if isinstance(node, str) else json.dumps(node))
    elif cmd == "classify":
        print("\n".join(paths.classify(argv[2:] or sys.stdin.read().splitlines(), CFG["risk"])))
    elif cmd == "project-config":
        print(project_config(*argv[2:13]))
    elif cmd == "package-profile":
        print(package_profile())
    elif cmd == "template-files":
        print("\n".join(template_files(argv[2], argv[3])))
    elif cmd == "codeowners":
        print(codeowners(project(arg)))
    elif cmd == "protected":
        print(protected(project(arg)))
    elif cmd == "toolchain":
        print(toolchain(arg))
    elif cmd == "readers":
        print("\n".join(readers(arg)))
    elif cmd == "ci-file":
        sys.stdout.write(ci_file(project(arg)))
    elif cmd == "ci-path":
        print(ci_path(project(arg)))
    elif cmd == "claude-project":
        print(claude_project(project(arg)))
    elif cmd == "check":
        errors = check(project(arg), arg)
        if errors:
            sys.exit("\n".join(errors))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
