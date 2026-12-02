"""Tests for the box statusline wrapper that run.sh generates (spec 0021).

The wrapper is taken from run.sh's WRAP heredoc as-is, with only the path of
the host statusline swapped for a stub, and run under plain sh.

Run: python3 -m unittest lib/test_statusline.py
"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RUN = os.path.join(os.path.dirname(HERE), "run.sh")
ORIGINAL = "/home/claude/.claude/statusline-command.original.sh"

YELLOW, RED, RESET = "\033[33m", "\033[31m", "\033[0m"


def wrapper_source():
    with open(RUN, encoding="utf-8") as f:
        text = f.read()
    m = re.search(r"<<'WRAP'\n(.*?)\nWRAP\n", text, re.S)
    assert m, "WRAP heredoc not found in run.sh"
    assert ORIGINAL in m.group(1)
    return m.group(1)


class StatuslineWrapperTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.host = os.path.join(self.tmp, "original.sh")
        self.wrap = os.path.join(self.tmp, "wrap.sh")
        with open(self.wrap, "w", encoding="utf-8") as f:
            f.write(wrapper_source().replace(ORIGINAL, self.host) + "\n")

    def run_wrap(self, host_out, flags=None, rejected=None):
        with open(self.host, "w", encoding="utf-8") as f:
            f.write("cat >/dev/null\nprintf '%s' " + "'" + host_out + "'\n")
        env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin")}
        if flags is not None:
            env["CLAUDE_DOCKER_FLAGS"] = flags
        if rejected is not None:
            env["CLAUDE_DOCKER_REJECTED_TOKENS"] = rejected
        r = subprocess.run(["sh", self.wrap], input='{"x":1}', env=env,
                           capture_output=True, text=True, check=True)
        return r.stdout

    def test_both_tags_go_on_line_two(self):
        out = self.run_wrap("host | Opus", flags="ado,jira,sonar", rejected="sonar")
        self.assertEqual(
            out,
            "host | Opus\n"
            f"{YELLOW}docker:ado,jira,sonar{RESET} {RED}token-dead:sonar{RESET}")

    def test_docker_tag_alone(self):
        out = self.run_wrap("host", flags="gh")
        self.assertEqual(out, f"host\n{YELLOW}docker:gh{RESET}")

    def test_token_dead_alone(self):
        out = self.run_wrap("host", rejected="glab")
        self.assertEqual(out, f"host\n{RED}token-dead:glab{RESET}")

    def test_no_tags_is_passthrough(self):
        self.assertEqual(self.run_wrap("host | Opus | ctx"), "host | Opus | ctx")

    def test_empty_tag_variables_count_as_unset(self):
        self.assertEqual(self.run_wrap("host", flags="", rejected=""), "host")

    def test_empty_host_output_prints_only_tags(self):
        self.assertEqual(self.run_wrap("", flags="gh"), f"{YELLOW}docker:gh{RESET}")

    def test_no_trailing_space_or_newline(self):
        out = self.run_wrap("host", flags="gh", rejected="glab")
        self.assertFalse(out.endswith((" ", "\n")))


if __name__ == "__main__":
    unittest.main()
