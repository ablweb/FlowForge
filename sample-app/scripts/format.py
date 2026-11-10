#!/usr/bin/env python3
"""Fixes what scripts/lint.py reports and a program can fix safely: tabs, trailing whitespace, the final newline
and the unused names of a one-line import. Files are the arguments; anything that is not a .py file is left alone.
What it cannot fix (a line over 120 characters, an unused name of a multi-line import) stays for lint to report."""
import ast
import pathlib
import sys


def fix_imports(text):
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return text
    used = {n.id for n in ast.walk(tree) if isinstance(n, ast.Name)}
    lines = text.split("\n")
    edits = []
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Import, ast.ImportFrom)) or node.lineno != node.end_lineno:
            continue
        keep = [a for a in node.names if (a.asname or a.name).split(".")[0] in used]
        if len(keep) == len(node.names):
            continue
        names = ", ".join(a.name + (f" as {a.asname}" if a.asname else "") for a in keep)
        indent = " " * node.col_offset
        if not keep:
            edits.append((node.lineno - 1, None))
        elif isinstance(node, ast.Import):
            edits.append((node.lineno - 1, f"{indent}import {names}"))
        else:
            edits.append((node.lineno - 1, f"{indent}from {'.' * node.level}{node.module or ''} import {names}"))
    for no, new in sorted(edits, reverse=True):
        if new is None:
            del lines[no]
        else:
            lines[no] = new
    return "\n".join(lines)


def fix(path):
    text = path.read_text()
    out = "\n".join(line.expandtabs(4).rstrip() for line in text.splitlines()) + "\n" if text.strip() else text
    if path.name != "__init__.py":
        out = fix_imports(out)
    if out != text:
        path.write_text(out)


def main(args):
    for arg in args:
        path = pathlib.Path(arg)
        if path.suffix == ".py" and path.is_file():
            fix(path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
