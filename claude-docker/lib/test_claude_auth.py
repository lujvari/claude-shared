"""Tests for run.sh --claude-auth (staging copy + background sync loop).

Uses a stub docker that records its argv and, while "running", lists the
claude_auth_sync.py loop processes. Only fake credentials, in temp dirs.

Run: python3 -m unittest lib/test_claude_auth.py
"""

import os
import shutil
import stat
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RUN = os.path.join(os.path.dirname(HERE), "run.sh")

DOCKER = """#!/bin/sh
printf '%s\\0' "$@" >> "$STUB_LOG"
printf '\\n' >> "$STUB_LOG"
if [ "$1" = run ]; then
  sleep 1
  pgrep -f 'claude_auth_sync.py loop' > "$STUB_LOOPS"
fi
exit 0
"""


class ClaudeAuthTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        self.home = os.path.join(self.tmp, "home")
        self.cfg = os.path.join(self.tmp, "cfg")
        self.ws = os.path.join(self.tmp, "root", "grp", "demo")
        self.bus = os.path.join(self.tmp, "root", ".agent-bus")
        for d in (self.bin, self.home, self.cfg, self.ws, self.bus):
            os.makedirs(d)
        docker = os.path.join(self.bin, "docker")
        with open(docker, "w") as f:
            f.write(DOCKER)
        os.chmod(docker, os.stat(docker).st_mode | stat.S_IEXEC)
        self.log = os.path.join(self.tmp, "calls")
        self.loops = os.path.join(self.tmp, "loops")
        self.staging = os.path.join(self.home, ".cache", "claude-docker",
                                    "claude-auth", ".credentials.json")

    def run_sh(self, **extra):
        env = {**extra, "PATH": f"{self.bin}:/usr/bin:/bin", "HOME": self.home, "TERM": "dumb",
               "STUB_LOG": self.log, "STUB_LOOPS": self.loops,
               "CLAUDE_DOCKER_BUS_DIR": self.bus, "CLAUDE_DOCKER_CONFIG_DIR": self.cfg}
        return subprocess.run(["bash", RUN, "--claude-auth", self.ws], env=env,
                              stdin=subprocess.DEVNULL, capture_output=True, text=True)

    def docker_run(self):
        if not os.path.exists(self.log):
            return None
        with open(self.log) as f:
            for line in f.read().split("\n"):
                argv = line.split("\0")[:-1]
                if argv and argv[0] == "run":
                    return argv
        return None

    def test_staging_mount_and_loop_lifecycle(self):
        with open(os.path.join(self.cfg, ".credentials.json"), "w") as f:
            f.write('{"fake": "token-1"}')
        r = self.run_sh()
        self.assertEqual(r.returncode, 0, r.stderr)
        argv = self.docker_run()
        self.assertIn(f"{self.staging}:/home/claude/.claude/.credentials.json", argv)
        with open(self.staging) as f:
            self.assertEqual(f.read(), '{"fake": "token-1"}')
        with open(self.loops) as f:
            self.assertTrue(f.read().split(), "no sync loop while docker ran")
        time.sleep(0.5)
        gone = subprocess.run(["pgrep", "-f", f"claude_auth_sync.py loop .*{self.home}"],
                              capture_output=True, text=True)
        self.assertEqual(gone.stdout.strip(), "", "sync loop survived run.sh")

    def test_missing_host_credentials_never_launches(self):
        r = self.run_sh()
        self.assertEqual(r.returncode, 1)
        self.assertIn("not found", r.stderr)
        self.assertIsNone(self.docker_run())

    def test_seed_failure_falls_back_to_direct_mount(self):
        host = os.path.join(self.cfg, ".credentials.json")
        with open(host, "w") as f:
            f.write('{"fake": "token-1"}')
        blocker = os.path.join(self.tmp, "not-a-dir")
        open(blocker, "w").close()
        r = self.run_sh(CLAUDE_DOCKER_AUTH_STAGING_DIR=os.path.join(blocker, "auth"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("mounting the host file directly", r.stderr)
        self.assertIn(f"{host}:/home/claude/.claude/.credentials.json", self.docker_run())
        self.assertNotIn("token-1", r.stdout + r.stderr)


if __name__ == "__main__":
    unittest.main()
