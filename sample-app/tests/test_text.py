import unittest

from wordtools.text import slugify, word_count


class SlugifyTest(unittest.TestCase):
    def test_basic(self):
        self.assertEqual(slugify("Hello, World!"), "hello-world")

    def test_collapses_runs(self):
        self.assertEqual(slugify("a  --  b"), "a-b")

    def test_strips_edges(self):
        self.assertEqual(slugify("  Hi!  "), "hi")

    def test_empty(self):
        self.assertEqual(slugify(""), "")


class WordCountTest(unittest.TestCase):
    def test_counts_words(self):
        self.assertEqual(word_count("a b  c"), 3)

    def test_empty(self):
        self.assertEqual(word_count(""), 0)
