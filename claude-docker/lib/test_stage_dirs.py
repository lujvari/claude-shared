"""Tests for lib/stage-dirs.sh stage_dirs_sweep (spec 0026).

A stub `docker` on PATH answers `docker ps` with $STUB_PS; with no stub on
PATH, docker is missing.

Run: python3 -m unittest lib/test_stage_dirs.py
"""

import os
import shutil
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "stage-dirs.sh")

DOCKER = """#!/bin/sh
printf '%s' "$STUB_PS"
"""


class SweepTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.root = os.path.join(self.tmp, "cache")
        self.bin = os.path.join(self.tmp, "bin")
        os.makedirs(self.root)
        os.makedirs(self.bin)
        self.live = subprocess.Popen(["sleep", "60"])
        self.addCleanup(self.live.kill)
        dead = subprocess.Popen(["true"])
        dead.wait()
        self.dead_pid = dead.pid

    def mk(self, name, owner=None, age_days=0):
        d = os.path.join(self.root, name)
        os.makedirs(os.path.join(d, "skills"))
        if owner is not None:
            with open(os.path.join(d, ".owner"), "w") as f:
                f.write(f"{owner}\n")
        if age_days:
            t = time.time() - age_days * 86400
            os.utime(d, (t, t))
        return d

    def sweep(self, docker=True, ps=""):
        if docker:
            p = os.path.join(self.bin, "docker")
            with open(p, "w") as f:
                f.write(DOCKER)
            os.chmod(p, 0o755)
        env = {"PATH": self.bin + ":/usr/bin:/bin", "STUB_PS": ps}
        script = f'set -euo pipefail; set -E; . "{LIB}"; stage_dirs_sweep "{self.root}"; echo OK'
        r = subprocess.run(["bash", "-c", script], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "OK")
        self.assertEqual(r.stderr, "")

    def exists(self, d):
        return os.path.isdir(d)

    def test_dead_owner_removed_live_owner_kept(self):
        a = self.mk("host.aaaaaa", owner=self.dead_pid)
        b = self.mk("host.bbbbbb", owner=self.live.pid)
        self.sweep()
        self.assertFalse(self.exists(a))
        self.assertTrue(self.exists(b))

    def test_legacy_old_removed_when_no_box_runs(self):
        c = self.mk("host.cccccc", age_days=2)
        e = self.mk("host.eeeeee")
        self.sweep(ps="")
        self.assertFalse(self.exists(c))
        self.assertTrue(self.exists(e))

    def test_legacy_kept_while_a_box_runs(self):
        c = self.mk("host.cccccc", age_days=2)
        self.sweep(ps="abc123\n")
        self.assertTrue(self.exists(c))

    def test_legacy_kept_without_docker(self):
        c = self.mk("host.cccccc", age_days=2)
        self.sweep(docker=False)
        self.assertTrue(self.exists(c))

    def test_empty_root_and_garbage_owner(self):
        self.sweep()
        g = self.mk("host.gggggg", owner="not-a-pid", age_days=2)
        self.sweep()
        self.assertTrue(self.exists(g))


if __name__ == "__main__":
    unittest.main()
