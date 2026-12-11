"""Tests for lib/timezone.sh host_tz (spec 0027).

Fake host paths: a temp symlink stands in for /etc/localtime and a temp
file for /etc/timezone.

Run: python3 -m unittest lib/test_timezone.py
"""

import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "timezone.sh")


class HostTzTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.localtime = os.path.join(self.tmp, "localtime")
        self.tzfile = os.path.join(self.tmp, "timezone")

    def link(self, target_rel):
        target = os.path.join(self.tmp, target_rel)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        open(target, "w").close()
        os.symlink(target, self.localtime)

    def run_tz(self, override=None):
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_DOCKER_TZ"}
        if override is not None:
            env["CLAUDE_DOCKER_TZ"] = override
        p = subprocess.run(
            ["bash", "-c", '. "$0"; host_tz "$1" "$2"', LIB,
             self.localtime, self.tzfile],
            env=env, capture_output=True, text=True)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout.strip(), p.stderr

    def test_host_zone_followed(self):  # REQ-1
        self.link("usr/share/zoneinfo/Europe/Amsterdam")
        self.assertEqual(self.run_tz(), ("Europe/Amsterdam", ""))

    def test_override_wins(self):  # REQ-2
        self.link("usr/share/zoneinfo/Europe/Amsterdam")
        self.assertEqual(self.run_tz("America/New_York")[0], "America/New_York")

    def test_missing_localtime_is_utc(self):  # REQ-3
        self.assertEqual(self.run_tz(), ("UTC", ""))

    def test_non_zoneinfo_link_is_utc(self):  # REQ-3
        self.link("somewhere/else")
        self.assertEqual(self.run_tz()[0], "UTC")

    def test_bad_override_is_utc_with_warning(self):  # REQ-3
        self.link("usr/share/zoneinfo/Europe/Amsterdam")
        out, err = self.run_tz("../../etc/passwd")
        self.assertEqual(out, "UTC")
        self.assertIn("../../etc/passwd", err)

    def test_timezone_file_fallback(self):
        with open(self.tzfile, "w") as f:
            f.write("Europe/Amsterdam\n")
        self.assertEqual(self.run_tz()[0], "Europe/Amsterdam")

    def test_bad_timezone_file_is_utc(self):
        with open(self.tzfile, "w") as f:
            f.write("not a zone; rm -rf /\n")
        self.assertEqual(self.run_tz()[0], "UTC")


if __name__ == "__main__":
    unittest.main()
