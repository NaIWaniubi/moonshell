#!/usr/bin/env python3
"""Behavioral regressions executable against an existing moonshell binary.

Usage: python -I test/engine_regression.py PATH_TO_MOONSHELL
"""

import json
from pathlib import Path
import subprocess
import sys
import unittest


BINARY = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 else None
if BINARY is None or not BINARY.is_file():
    raise SystemExit("usage: engine_regression.py PATH_TO_MOONSHELL")


class EngineRegressionTests(unittest.TestCase):
    def run_shell(self, script: str, *options: str):
        completed = subprocess.run(
            [str(BINARY), *options, "--trace-json", "-c", script],
            check=False,
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertEqual(completed.stderr, "")
        return completed.returncode, json.loads(completed.stdout)

    def test_parameter_operator_precedes_hyphenated_replacement(self):
        status, report = self.run_shell(
            "X=set; printf '%s\\n' \"${X:+a-b}\"; "
            "X=; printf '%s\\n' \"${X:=a-b}\" \"$X\""
        )
        self.assertEqual(status, 0)
        self.assertEqual(report["status"], 0)
        self.assertEqual(report["stdout"], "a-b\na-b\na-b\n")

    def test_output_budget_halts_later_side_effects_and_status(self):
        status, report = self.run_shell(
            "printf 123456; touch /after; true", "--max-output-bytes", "4"
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertNotIn("/after", report["fs"]["files"])
        self.assertLessEqual(len(report["stdout"].encode()), 4)

    def test_output_budget_prevents_and_or_fallback_side_effect(self):
        status, report = self.run_shell(
            "printf 123456 || touch /after; true", "--max-output-bytes", "4"
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertNotIn("/after", report["fs"]["files"])

    def test_output_budget_during_word_expansion_skips_command_and_redirection(self):
        status, report = self.run_shell(
            'touch "$(printf 123456)" >/redirected', "--max-output-bytes", "4"
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertLessEqual(len(report["stdout"].encode()), 4)
        self.assertNotIn("/1234", report["fs"]["files"])
        self.assertNotIn("/redirected", report["fs"]["files"])
        self.assertFalse(any(event["kind"] == "redirect" for event in report["trace"]))
        self.assertFalse(
            any(
                event["kind"] == "command" and event["detail"].startswith("touch ")
                for event in report["trace"]
            )
        )

    def test_output_budget_during_assignment_expansion_skips_later_expansion_and_command(self):
        status, report = self.run_shell(
            'X="$(printf 123456)" Y="$(touch /later-assignment)" touch /assigned',
            "--max-output-bytes",
            "4",
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertNotIn("/later-assignment", report["fs"]["files"])
        self.assertNotIn("/assigned", report["fs"]["files"])

    def test_output_budget_during_input_target_expansion_skips_redirection(self):
        status, report = self.run_shell(
            'cat <"$(printf 123456)"', "--max-output-bytes", "4"
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertFalse(any(event["kind"] == "redirect" for event in report["trace"]))

    def test_output_budget_stops_later_word_and_redirection_target_expansion(self):
        status, report = self.run_shell(
            'touch "$(printf 123456)" "$(touch /later-word)" '
            '<"$(touch /later-target)"',
            "--max-output-bytes",
            "4",
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertNotIn("/later-word", report["fs"]["files"])
        self.assertNotIn("/later-target", report["fs"]["files"])
        self.assertFalse(any(event["kind"] == "redirect" for event in report["trace"]))

    def test_output_budget_stops_later_parts_inside_one_word(self):
        status, report = self.run_shell(
            'touch "$(printf 123456)$(touch /later-part)"',
            "--max-output-bytes",
            "4",
        )
        self.assertEqual(status, 125)
        self.assertEqual(report["status"], 125)
        self.assertNotIn("/later-part", report["fs"]["files"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
