"""Tests for the box statusline wrapper that run.sh generates (specs 0021, 0022).

The wrapper is taken from run.sh's WRAP heredoc as-is, with only the paths of
the host statusline and of hooks/idle-handoff.py swapped for stubs, and run
under plain sh.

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
IDLE = "/home/claude/.claude/hooks/idle-handoff.py"
SETTINGS = "/home/claude/.claude/settings.json"

YELLOW, RED, RESET = "\033[33m", "\033[31m", "\033[0m"
CYAN, GREEN = "\033[36m", "\033[32m"


def wrapper_source():
    with open(RUN, encoding="utf-8") as f:
        text = f.read()
    m = re.search(r"<<'WRAP'\n(.*?)\nWRAP\n", text, re.S)
    assert m, "WRAP heredoc not found in run.sh"
    assert ORIGINAL in m.group(1) and IDLE in m.group(1) and SETTINGS in m.group(1)
    return m.group(1)


class StatuslineWrapperTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.host = os.path.join(self.tmp, "original.sh")
        self.idle = os.path.join(self.tmp, "idle-handoff.py")
        self.settings = os.path.join(self.tmp, "settings.json")
        self.wired(True)
        self.wrap = os.path.join(self.tmp, "wrap.sh")
        with open(self.wrap, "w", encoding="utf-8") as f:
            f.write(wrapper_source().replace(ORIGINAL, self.host)
                    .replace(IDLE, self.idle)
                    .replace(SETTINGS, self.settings) + "\n")

    def wired(self, on):
        """Stub settings.json, naming the idle hook or not."""
        cmd = "python3 idle-handoff.py stop" if on else "true"
        with open(self.settings, "w", encoding="utf-8") as f:
            f.write('{"hooks": {"Stop": [{"command": "%s"}]}}' % cmd)

    def idle_prints(self, text):
        """Stub hooks/idle-handoff.py: `tags` echoes its stdin into a file and
        prints text."""
        with open(self.idle, "w", encoding="utf-8") as f:
            f.write("import sys\n"
                    f"open({self.tmp + '/idle-in'!r}, 'w').write(sys.stdin.read())\n"
                    "assert sys.argv[1] == 'tags'\n"
                    f"sys.stdout.write({text!r})\n")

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

    def test_idle_tags_join_line_two(self):
        self.idle_prints(f"{CYAN}cold{RESET} {GREEN}handoff ready{RESET}")
        out = self.run_wrap("host", flags="gh")
        self.assertEqual(
            out, f"host\n{YELLOW}docker:gh{RESET} {CYAN}cold{RESET} "
                 f"{GREEN}handoff ready{RESET}")
        with open(os.path.join(self.tmp, "idle-in"), encoding="utf-8") as f:
            self.assertEqual(f.read(), '{"x":1}')

    def test_idle_tag_alone_makes_line_two(self):
        self.idle_prints(f"{CYAN}cold{RESET}")
        self.assertEqual(self.run_wrap("host"), f"host\n{CYAN}cold{RESET}")

    def test_idle_prints_nothing_is_passthrough(self):
        self.idle_prints("")
        self.assertEqual(self.run_wrap("host"), "host")

    def test_idle_hook_unwired_is_passthrough(self):
        self.idle_prints(f"{GREEN}handoff ready{RESET}")
        self.wired(False)
        self.assertEqual(self.run_wrap("host"), "host")
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "idle-in")))

    def test_idle_settings_missing_is_passthrough(self):
        self.idle_prints(f"{CYAN}cold{RESET}")
        os.remove(self.settings)
        self.assertEqual(self.run_wrap("host"), "host")

    def test_idle_hook_missing_is_passthrough(self):
        self.assertFalse(os.path.exists(self.idle))
        self.assertEqual(self.run_wrap("host", flags="gh"), f"host\n{YELLOW}docker:gh{RESET}")

    def test_idle_hook_failing_is_ignored(self):
        with open(self.idle, "w", encoding="utf-8") as f:
            f.write("import sys\nsys.stderr.write('boom')\nsys.exit(1)\n")
        self.assertEqual(self.run_wrap("host"), "host")


if __name__ == "__main__":
    unittest.main()
