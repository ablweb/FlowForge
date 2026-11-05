"""wordtools command line: read text on stdin, print a short report."""
import sys

from wordtools.text import slugify, word_count


def report(text):
    """Three line report: lines, words, slug."""
    return "lines: {}\nwords: {}\nslug: {}\n".format(
        len(text.splitlines()), word_count(text), slugify(text))


def main(stdin=None, stdout=None):
    stdin = stdin or sys.stdin
    stdout = stdout or sys.stdout
    stdout.write(report(stdin.read()))
    return 0
