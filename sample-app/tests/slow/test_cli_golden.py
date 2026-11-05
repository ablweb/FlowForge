import os
import pathlib
import subprocess
import sys
import unittest

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE.parent.parent / "src"


class GoldenReportTest(unittest.TestCase):
    def test_report_matches_golden_file(self):
        env = {**os.environ, "PYTHONPATH": str(SRC)}
        done = subprocess.run([sys.executable, "-m", "wordtools"], input=(HERE / "golden" / "input.txt").read_text(),
                              capture_output=True, text=True, check=True, env=env)
        self.assertEqual(done.stdout, (HERE / "golden" / "report.txt").read_text())
