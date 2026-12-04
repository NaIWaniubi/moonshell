#!/usr/bin/env python3
"""Static regressions for the POSIX native runner's process-group cleanup."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "src" / "native" / "native_stub.c").read_text(encoding="utf-8")
POSIX_RUNNER = SOURCE.split("#else\n  FILE *input", 1)[1].split("\n#endif", 1)[0]


class NativeStubProcessGroupTests(unittest.TestCase):
    def test_posix_child_and_parent_create_process_group(self):
        child_match = re.search(
            r"if \(child == 0\) \{(.*?)execl\(", POSIX_RUNNER, re.DOTALL
        )
        self.assertIsNotNone(child_match)
        self.assertRegex(child_match.group(1), r"setpgid\(0,\s*0\)")

        parent_body = POSIX_RUNNER.split("if (child < 0)", 1)[1].split(
            "uint64_t started", 1
        )[0]
        self.assertRegex(parent_body, r"setpgid\(child,\s*child\)")
        self.assertIn("EACCES", parent_body)
        self.assertIn("ESRCH", parent_body)

    def test_posix_timeout_kills_process_group_and_reaps_child(self):
        timeout_body = POSIX_RUNNER.split(
            "if (bytes > (uint64_t)max_output_bytes", 1
        )[1].split("} else {", 1)[0]
        self.assertRegex(timeout_body, r"killpg\(child,\s*SIGKILL\)")
        self.assertRegex(timeout_body, r"kill\(child,\s*SIGKILL\)")
        self.assertRegex(timeout_body, r"waitpid\(child,\s*&status,\s*0\)")


if __name__ == "__main__":
    unittest.main(verbosity=2)
