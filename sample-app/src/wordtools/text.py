"""Small text helpers used by the wordtools command line."""
import re

_NON_ALNUM = re.compile(r"[^a-z0-9]+")


def slugify(text):
    """Lowercase ASCII slug: every run of other characters becomes one hyphen."""
    return _NON_ALNUM.sub("-", text.lower()).strip("-")


def word_count(text):
    """Number of whitespace separated words."""
    return len(text.split())
