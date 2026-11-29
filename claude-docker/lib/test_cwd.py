"""Tests for run.sh --cwd, driven through a stub docker that records its calls.

Covers the start directory for both flag forms, a symlink inside the
workspace, unchanged mounts and mailbox key, and every refusal (none of which
may reach `docker run`).

Run: python3 -m unittest lib/test_cwd.py
"""

import os
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RUN = os.path.join(os.path.dirname(HERE), "run.sh")

DOCKER = """#!/bin/sh
printf '%s\\0' "$@" >> "$STUB_LOG"
printf '\\n' >> "$STUB_LOG"
exit 0
"""


class CwdTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        self.home = os.path.join(self.tmp, "home")
        self.bus = os.path.join(self.tmp, "root", ".agent-bus")
        self.ws = os.path.join(self.tmp, "root", "grp", "demo")
        for d in (self.bin, os.path.join(self.home, ".claude"), self.bus,
                  os.path.join(self.ws, "sub", "deep"), os.path.join(self.tmp, "outside")):
            os.makedirs(d)
        os.symlink(os.path.join(self.ws, "sub", "deep"), os.path.join(self.ws, "link-in"))
        os.symlink(os.path.join(self.tmp, "outside"), os.path.join(self.ws, "link-out"))
        docker = os.path.join(self.bin, "docker")
        with open(docker, "w") as f:
            f.write(DOCKER)
        os.chmod(docker, os.stat(docker).st_mode | stat.S_IEXEC)
        self.log = os.path.join(self.tmp, "calls")

    def run_sh(self, *args):
        if os.path.exists(self.log):
            os.remove(self.log)
        env = {"PATH": f"{self.bin}:/usr/bin:/bin", "HOME": self.home, "TERM": "dumb",
               "STUB_LOG": self.log, "CLAUDE_DOCKER_BUS_DIR": self.bus}
        return subprocess.run(["bash", RUN, *args], env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True)

    def docker_run(self):
        """argv of the `docker run` call, or None when there was none."""
        if not os.path.exists(self.log):
            return None
        with open(self.log) as f:
            for line in f.read().split("\n"):
                argv = line.split("\0")[:-1]
                if argv and argv[0] == "run":
                    return argv
        return None

    @staticmethod
    def opt(argv, flag):
        return [argv[i + 1] for i, a in enumerate(argv[:-1]) if a == flag]

    def start_dir(self, *args):
        r = self.run_sh(*args)
        self.assertEqual(r.returncode, 0, r.stderr)
        return self.opt(self.docker_run(), "-w")

    def test_both_forms_set_the_start_dir(self):
        self.assertEqual(self.start_dir("--cwd", "sub", self.ws), ["/workspaces/demo/sub"])
        self.assertEqual(self.start_dir("--cwd=sub/deep", self.ws), ["/workspaces/demo/sub/deep"])

    def test_default_is_the_workspace_root(self):
        self.assertEqual(self.start_dir(self.ws), ["/workspaces/demo"])
        self.assertEqual(self.start_dir("--cwd", ".", self.ws), ["/workspaces/demo"])

    def test_symlink_inside_resolves_to_its_target(self):
        self.assertEqual(self.start_dir("--cwd", "link-in", self.ws), ["/workspaces/demo/sub/deep"])

    def test_mounts_and_mailbox_unchanged(self):
        def view():
            r = self.run_sh(*args, self.ws)
            self.assertEqual(r.returncode, 0, r.stderr)
            argv = self.docker_run()
            ws_mounts = [v for v in self.opt(argv, "-v") if ":/workspaces/" in v]
            key = [e for e in self.opt(argv, "-e") if e.startswith("AGENT_BUS_SELF=")]
            return ws_mounts, key
        args = ()
        base = view()
        args = ("--cwd", "sub")
        self.assertEqual(view(), base)
        self.assertEqual(base[1], ["AGENT_BUS_SELF=grp.demo"])

    def test_refusals_never_launch(self):
        for args, msg in ((["--cwd"], "--cwd needs a directory"),
                          (["--cwd="], "--cwd needs a directory"),
                          (["--cwd", ""], "--cwd needs a directory"),
                          (["--cwd", "/etc"], "is absolute"),
                          (["--cwd", "../grp"], "must not contain '..'"),
                          (["--cwd", "sub/../sub"], "must not contain '..'"),
                          (["--cwd", "missing"], "no such directory"),
                          (["--cwd", "link-out"], "leads outside")):
            # Workspace first, so a dangling --cwd can't take it as its value.
            r = self.run_sh(self.ws, *args)
            self.assertEqual(r.returncode, 1, args)
            self.assertIn(msg, r.stderr, args)
            self.assertIsNone(self.docker_run(), args)


if __name__ == "__main__":
    unittest.main()
