"""The go reader of the architecture model (.claude/hooks/model.py): the description of a file is the comment before its package clause; the model holds the structure only."""
import re

LANG = {".go": "Go"}
TEST = re.compile(r"(^|/)[^/]*_test\.go$")
SKIP = {"vendor"}


def describe(rel, text):
    m = re.search(r"((?://[^\n]*\n)+)package ", text)
    return re.sub(r"^\s*Package \w+ ", "", m.group(1).replace("//", "")) if m else ""


def edges(files, texts, prefixes):
    return set()
