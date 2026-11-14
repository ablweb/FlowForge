#!/usr/bin/env python3
"""A syntax check of a Structurizr DSL file, for the checks (no Structurizr CLI here): strings and braces balance, identifiers are unique,
every relationship names defined identifiers, every view names a defined element. usage: dsl-check.py FILE. Prints the problems, exit 1 if any."""
import re
import sys


def problems(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    out, depth, ids, rels, refs = [], 0, set(), [], []
    for n, line in enumerate(text.splitlines(), 1):
        if line.count('"') % 2:
            out.append(f"line {n}: unbalanced quote")
        bare = re.sub(r'"[^"]*"', '""', line)
        depth += bare.count("{") - bare.count("}")
        if depth < 0:
            out.append(f"line {n}: unexpected }}")
        if m := re.match(r"\s*(\w+)\s*=\s*\w+\s", bare):
            if m.group(1) in ids:
                out.append(f"line {n}: duplicate identifier {m.group(1)}")
            ids.add(m.group(1))
        if m := re.match(r"\s*(\w+)\s*->\s*(\w+)", bare):
            rels.append((n, m.group(1), m.group(2)))
        if m := re.match(r"\s*(container|component|systemContext)\s+(\w+)\s", bare):
            refs.append((n, m.group(2)))
    if depth:
        out.append("unbalanced braces")
    out += [f"line {n}: {x} is not defined" for n, *ends in rels + [(n, r) for n, r in refs] for x in ends if x not in ids]
    return out


if __name__ == "__main__":
    found = problems(open(sys.argv[1]).read())
    print("\n".join(found))
    sys.exit(1 if found else 0)
