#!/usr/bin/env python3
"""Static guards for expansion-time output-budget enforcement.

The behavioral CLI regressions live in engine_regression.py. These checks cover
source ordering that can be verified without rebuilding MoonBit.
"""

import os
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
SOURCE_PATH = Path(
    os.environ.get(
        "MOONSHELL_ENGINE_SOURCE", ROOT / "src" / "exec" / "engine.mbt"
    )
)
SOURCE = SOURCE_PATH.read_text(encoding="utf-8")
EXEC_SIMPLE = SOURCE.split("fn Shell::exec_simple", 1)[1].split(
    "fn Shell::execute_words", 1
)[0]


class EngineBudgetGuardTests(unittest.TestCase):
    def test_assignment_expansion_checks_budget_before_assignment(self):
        self.assertRegex(
            EXEC_SIMPLE,
            r"(?s)"
            + re.escape("for assignment in command.assignments")
            + r".*?"
            + re.escape("let value = self.expand_concat(assignment.value)")
            + r".*?"
            + re.escape("if self.output_exceeded")
            + r".*?"
            + re.escape("self.set_var(assignment.name, value)"),
        )

    def test_word_expansion_checks_budget_before_next_word(self):
        self.assertNotIn("command.words.map", EXEC_SIMPLE)
        self.assertRegex(
            EXEC_SIMPLE,
            r"(?s)"
            + re.escape("for word in command.words")
            + r".*?"
            + re.escape("let expanded = self.expand_word(word)")
            + r".*?"
            + re.escape("if self.output_exceeded"),
        )

    def test_redirection_targets_check_budget_before_next_target(self):
        self.assertNotIn("command.redirections.map", EXEC_SIMPLE)
        self.assertRegex(
            EXEC_SIMPLE,
            r"(?s)"
            + re.escape("for redirection in command.redirections")
            + r".*?"
            + re.escape("let target = self.expand_concat(redirection.target)")
            + r".*?"
            + re.escape("if self.output_exceeded"),
        )

    def test_final_budget_guard_precedes_command_execution(self):
        self.assertIn("redirection_targets.push(target)", EXEC_SIMPLE)
        last_target_index = EXEC_SIMPLE.index("redirection_targets.push(target)")
        execute_index = EXEC_SIMPLE.index("self.execute_words")
        final_guard_index = EXEC_SIMPLE.rfind("if self.output_exceeded", 0, execute_index)
        self.assertGreater(final_guard_index, last_target_index)
        self.assertLess(final_guard_index, execute_index)


if __name__ == "__main__":
    unittest.main(verbosity=2)
