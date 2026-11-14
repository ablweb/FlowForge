#!/usr/bin/env python3
"""The architecture model of a project's code, as a Structurizr DSL workspace. The pipeline hook runs it (ci.model of .claude/wf.json) in
the developer's worktree when a task changed class B files, and commits the result with the change.

usage: model.py [--out FILE]      default docs/architecture.generated.dsl, in the current directory (the project)

The code is the files of class B (risk.B.paths of .claude/wf.json) in a language it knows (python, javascript, typescript, go, rust), tests
left out. One software system (the project), one container per top-level folder of a class B path, one component per file, described
by the file's first docstring or comment. Relationships (imports between project files) are read for python and javascript/typescript;
for the other languages the model holds the structure only. The output is deterministic (the same files give the same bytes) and holds no
count or date, so that two tasks that change different files do not conflict on its first line.
"""
import ast
import json
import os
import pathlib
import posixpath
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import paths  # noqa: E402  (the glob rules of the risk classes)

LANG = {".py": "Python", ".js": "JavaScript", ".jsx": "JavaScript", ".mjs": "JavaScript", ".cjs": "JavaScript", ".ts": "TypeScript",
        ".tsx": "TypeScript", ".go": "Go", ".rs": "Rust"}
JS = (".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx")
TEST = re.compile(r"(^|/)(test_[^/]*\.py|conftest\.py|[^/]*_test\.(py|go)|[^/]*\.(test|spec)\.[a-z]+)$")
SKIP = {"node_modules", "vendor", "target", "dist", "build", "__pycache__"}
OUT = "docs/architecture.generated.dsl"


def prefix_of(glob):
    """The literal folder a glob starts with: src/** -> src."""
    parts = []
    for seg in glob.split("/"):
        if "*" in seg or "?" in seg:
            break
        parts.append(seg)
    return "/".join(parts)


def sources(root, globs):
    """The code files, as sorted project-relative paths."""
    rx = [re.compile(paths.glob_to_regex(g)) for g in globs]
    found = []
    for d, dirs, files in os.walk(root):
        dirs[:] = [x for x in dirs if not x.startswith(".") and x not in SKIP]
        for f in files:
            rel = posixpath.relpath(os.path.join(d, f), root).replace(os.sep, "/")
            if os.path.splitext(f)[1] in LANG and not TEST.search(rel) and any(r.match(rel) for r in rx):
                found.append(rel)
    return sorted(found)


def first_line(text):
    return next((ln.strip(" \t*/#!") for ln in text.splitlines() if ln.strip(" \t*/#!")), "")


def describe(rel, text, tree):
    ext = os.path.splitext(rel)[1]
    if ext == ".py":
        return first_line(ast.get_docstring(tree) or "") if tree else ""
    if ext == ".go":
        m = re.search(r"((?://[^\n]*\n)+)package ", text)
        return re.sub(r"^Package \w+ ", "", first_line(m.group(1).replace("//", ""))) if m else ""
    m = re.match(r"\s*(/\*.*?\*/|(?://[^\n]*\n)+)", text, re.S) if ext != ".rs" else re.match(r"((?://![^\n]*\n)+)", text)
    return first_line(m.group(1).replace("//!", "")) if m else ""


def python_edges(files, prefixes, trees):
    """Imports of python files that name another project file."""
    dotted, modmap = {}, {}
    for f in files:
        for p in sorted(prefixes, key=len, reverse=True) + [""]:
            if p and not f.startswith(p + "/"):
                continue
            mod = f[len(p) + 1 if p else 0:-3].replace("/", ".")
            mod = mod[: -len(".__init__")] if mod.endswith(".__init__") else mod
            modmap.setdefault(mod, f)
            dotted.setdefault(f, mod)

    def resolve(name):   # the longest dotted prefix that is a project module
        while name:
            if name in modmap:
                return modmap[name]
            name = name.rpartition(".")[0]
        return None

    edges = set()
    for f, tree in trees.items():
        pkg = dotted[f] if f.endswith("__init__.py") else dotted[f].rpartition(".")[0]
        for node in ast.walk(tree):
            names = []
            if isinstance(node, ast.Import):
                names = [a.name for a in node.names]
            elif isinstance(node, ast.ImportFrom):
                base = node.module or ""
                if node.level:
                    up = pkg.split(".")[: max(len(pkg.split(".")) - (node.level - 1), 0)] if pkg else []
                    base = ".".join(up + ([node.module] if node.module else []))
                names = [f"{base}.{a.name}".strip(".") for a in node.names]   # the longest project module of each name
            for n in names:
                t = resolve(n) if n else None
                if t and t != f:
                    edges.add((f, t))
    return edges


def js_edges(files, texts):
    """Relative imports and requires of javascript/typescript files."""
    known, edges = set(files), set()
    for f in files:
        if not f.endswith(JS):
            continue
        for spec in re.findall(r"""(?:from|import|require)\s*\(?\s*['"](\.[^'"]*)['"]""", texts[f]):
            base = posixpath.normpath(posixpath.join(posixpath.dirname(f), spec))
            for c in [base] + [base + e for e in JS] + [f"{base}/index{e}" for e in JS]:
                if c in known:
                    if c != f:
                        edges.add((f, c))
                    break
    return edges


def q(s):
    return '"' + re.sub(r"\s+", " ", s.replace('"', "'").replace("\\", "/")).strip()[:120] + '"'


def main(argv):
    out = argv[argv.index("--out") + 1] if "--out" in argv else OUT
    cfg = json.loads((HERE.parent / "wf.json").read_text())
    globs = cfg["risk"]["B"]["paths"]
    prefixes = sorted({prefix_of(g) for g in globs} - {""})
    files = sources(".", globs)
    if not files:
        return
    texts = {f: pathlib.Path(f).read_text(errors="replace") for f in files}
    trees = {}
    for f in files:
        if f.endswith(".py"):
            try:
                trees[f] = ast.parse(texts[f])
            except SyntaxError:
                pass
    edges = sorted(python_edges([f for f in files if f.endswith(".py")], prefixes, trees) | js_edges(files, texts))

    used = {"sys"}

    def ident(prefix, name):
        base = prefix + re.sub(r"[^A-Za-z0-9]", "_", name)
        n, cand = 1, base
        while cand in used:
            n, cand = n + 1, f"{base}_{n}"
        used.add(cand)
        return cand

    tree_of, comp = {}, {}   # container name -> [file]; file -> (identifier, name)
    for f in files:
        p = max((x for x in prefixes if f.startswith(x + "/")), key=len, default="")
        rest = f[len(p) + 1 if p else 0:]
        c, _, inner = rest.partition("/")
        if not inner:
            c, inner = (p.rpartition("/")[2] or "root"), rest
        tree_of.setdefault(c, []).append(f)
        comp[f] = (ident("m_", f), inner)
    kid = {c: ident("k_", c) for c in sorted(tree_of)}
    app = cfg.get("app", "project").rpartition("/")[2]

    lines = ["/* Generated by .claude/hooks/model.py. Do not edit: the pipeline rewrites it when a task changes the code. */",
             f"workspace {q(app + ' (code)')} {q('The structure of the code, one component per file.')} {{",
             "    !impliedRelationships true", "    model {", f"        sys = softwareSystem {q(app)} {q('The project.')} {{"]
    for c in sorted(tree_of):
        langs = sorted({LANG[os.path.splitext(f)[1]] for f in tree_of[c]})
        lines.append(f"            {kid[c]} = container {q(c)} \"\" {q('/'.join(langs))} {{")
        for f in tree_of[c]:
            i, name = comp[f]
            lines.append(f"                {i} = component {q(name)} {q(describe(f, texts[f], trees.get(f)))} {q(LANG[os.path.splitext(f)[1]])}")
        lines.append("            }")
    lines += ["        }"] + [f"        {comp[a][0]} -> {comp[b][0]} \"imports\"" for a, b in edges]
    lines += ["    }", "    views {", "        container sys \"Containers\" {", "            include *", "            autolayout lr", "        }"]
    for c in sorted(tree_of):
        lines += [f"        component {kid[c]} \"Components_{kid[c]}\" {{", "            include *", "            autolayout lr", "        }"]
    lines += ["    }", "}"]
    new = "\n".join(lines) + "\n"
    dest = pathlib.Path(out)
    if not dest.exists() or dest.read_text() != new:
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(new)


if __name__ == "__main__":
    main(sys.argv)
