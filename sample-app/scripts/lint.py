#!/usr/bin/env python3
"""Minimal lint with the standard library: syntax, tabs, trailing whitespace, line length, unused imports."""
import ast
import pathlib
import sys

MAX_LINE = 120


def check(path):
    text = path.read_text()
    try:
        tree = ast.parse(text, str(path))
    except SyntaxError as exc:
        return [f"{path}:{exc.lineno}: syntax error: {exc.msg}"]
    problems = []
    for no, line in enumerate(text.splitlines(), 1):
        if "\t" in line:
            problems.append(f"{path}:{no}: tab character")
        if line != line.rstrip():
            problems.append(f"{path}:{no}: trailing whitespace")
        if len(line) > MAX_LINE:
            problems.append(f"{path}:{no}: line longer than {MAX_LINE}")
    if path.name != "__init__.py":
        imported = {}
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                imported.update({(a.asname or a.name).split(".")[0]: node.lineno for a in node.names})
            elif isinstance(node, ast.ImportFrom):
                imported.update({(a.asname or a.name): node.lineno for a in node.names})
        used = {n.id for n in ast.walk(tree) if isinstance(n, ast.Name)}
        problems += [f"{path}:{no}: unused import {name}" for name, no in imported.items() if name not in used]
    return problems


def main(args):
    problems = []
    for arg in args:
        for path in sorted(pathlib.Path(arg).rglob("*.py")):
            problems += check(path)
    print("\n".join(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
