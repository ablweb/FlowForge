"""The javascript and typescript reader of the architecture model (.claude/hooks/model.py): the description of a file is its leading comment, the relationships are its relative imports and requires."""
import posixpath
import re

LANG = {".js": "JavaScript", ".jsx": "JavaScript", ".mjs": "JavaScript", ".cjs": "JavaScript", ".ts": "TypeScript", ".tsx": "TypeScript"}
TEST = re.compile(r"(^|/)[^/]*\.(test|spec)\.[a-z]+$")
SKIP = {"node_modules", "dist", "build"}


def describe(rel, text):
    m = re.match(r"\s*(/\*.*?\*/|(?://[^\n]*\n)+)", text, re.S)
    return m.group(1).replace("//", "") if m else ""


def edges(files, texts, prefixes):
    """Relative imports and requires that name another project file."""
    known, found = set(files), set()
    for f in files:
        for spec in re.findall(r"""(?:from|import|require)\s*\(?\s*['"](\.[^'"]*)['"]""", texts[f]):
            base = posixpath.normpath(posixpath.join(posixpath.dirname(f), spec))
            for c in [base] + [base + e for e in LANG] + [f"{base}/index{e}" for e in LANG]:
                if c in known:
                    if c != f:
                        found.add((f, c))
                    break
    return found
