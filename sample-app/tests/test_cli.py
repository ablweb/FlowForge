import io
import unittest

from wordtools.cli import main, report


class ReportTest(unittest.TestCase):
    def test_report_mentions_counts(self):
        out = report("a b\nc")
        self.assertIn("lines: 2", out)
        self.assertIn("words: 3", out)

    def test_main_reads_stdin_and_writes_stdout(self):
        out = io.StringIO()
        self.assertEqual(main(io.StringIO("Hello World"), out), 0)
        self.assertIn("slug: hello-world", out.getvalue())
