"""The rust reader of the architecture model (.claude/hooks/model.py): the description of a file is its leading //! lines; the model holds the structure only."""
import re

LANG = {".rs": "Rust"}
TEST = re.compile(r"(^|/)tests/")
SKIP = {"target"}


def describe(rel, text):
    m = re.match(r"((?://![^\n]*\n)+)", text)
    return m.group(1).replace("//!", "") if m else ""


def edges(files, texts, prefixes):
    return set()
