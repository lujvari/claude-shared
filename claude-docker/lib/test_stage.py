"""Tests for lib/stage.sh and run.sh's --stage parsing, driven through stubs.

The stub broker records each call and answers `register` with scripted exit
codes; the stub docker answers `ps` with a scripted container id. Covers a
clean register and teardown, both live-box refusals, crash-leftover recovery,
a broker refusal, the detached on-demand watch, the stack lookup and the
warn-only failures of a stage it chose, and the flag checks run.sh makes
before anything else.

Run: python3 -m unittest lib/test_stage.py
"""

import fcntl
import json
import os
import shutil
import stat
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "stage.sh")
RUN = os.path.join(os.path.dirname(HERE), "run.sh")

BROKER = r"""#!/usr/bin/env python3
import json, os, sys
if sys.argv[1] == "watch":
    try:
        os.fstat(8)
        fd8 = True
    except OSError:
        fd8 = False
    rec = {"argv": sys.argv[1:], "bus": os.environ.get("CLAUDE_DOCKER_BUS_DIR"),
           "own_session": os.getsid(0) == os.getpid(), "fd8": fd8,
           "stdin_tty": os.isatty(0)}
    tmp = os.environ["STUB_WATCH"] + ".tmp"
    json.dump(rec, open(tmp, "w"))
    os.rename(tmp, os.environ["STUB_WATCH"])
    print("watch log line")
    sys.exit(0)
log = os.environ["STUB_LOG"]
calls = json.load(open(log)) if os.path.exists(log) else []
calls.append({"argv": sys.argv[1:], "bus": os.environ.get("CLAUDE_DOCKER_BUS_DIR")})
json.dump(calls, open(log, "w"))
if sys.argv[1] == "lookup":
    rc, _, out = os.environ.get("STUB_LOOKUP", "1:").partition(":")
    if out:
        print(out, file=sys.stderr if rc == "2" else sys.stdout)
    sys.exit(int(rc))
if sys.argv[1] == "register":
    codes = os.environ.get("STUB_REGISTER", "0").split(",")
    n = sum(1 for c in calls if c["argv"][0] == "register")
    rc = int(codes[min(n, len(codes)) - 1])
    if rc:
        print("unknown project: nope" if rc == 2 else "already registered")
    sys.exit(rc)
sys.exit(int(os.environ.get("STUB_TEARDOWN", "0")))
"""

DOCKER = """#!/bin/sh
[ "$1" = ps ] && printf '%s' "${STUB_PS:-}"
exit 0
"""


class StageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        os.makedirs(self.bin)
        self.broker = os.path.join(self.tmp, "stage_broker.py")
        self._write(self.broker, BROKER)
        self._write(os.path.join(self.bin, "docker"), DOCKER)
        self.log = os.path.join(self.tmp, "calls.json")
        self.watch = os.path.join(self.tmp, "watch.json")

    def _write(self, path, text):
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC)

    def run_lib(self, body, **env):
        script = f'set -euo pipefail\n. "{LIB}"\n{body}\n'
        e = {"PATH": f"{self.bin}:{os.environ['PATH']}", "HOME": self.tmp,
             "STUB_LOG": self.log, "STUB_WATCH": self.watch, **env}
        return subprocess.run(["bash", "-c", script], env=e, capture_output=True, text=True)

    def calls(self):
        if not os.path.exists(self.log):
            return []
        import json
        with open(self.log) as f:
            return [c["argv"] for c in json.load(f)]

    def start(self, **env):
        return self.run_lib(
            f'stage_start "{self.broker}" /bus-dir laslo.demo demo && echo "key=$STAGE_KEY"; '
            'stage_teardown; echo "after=$STAGE_KEY"', **env)

    def test_registers_then_tears_down(self):
        r = self.start()
        self.assertIn("key=laslo.demo", r.stdout)
        self.assertIn("after=", r.stdout)
        self.assertEqual(self.calls(), [["register", "laslo.demo", "demo"],
                                        ["teardown", "laslo.demo"]])

    def test_broker_gets_the_bus_dir(self):
        self.start()
        import json
        with open(self.log) as f:
            self.assertTrue(all(c["bus"] == "/bus-dir" for c in json.load(f)))

    def test_held_lock_refuses_without_registering(self):
        locks = os.path.join(self.tmp, ".cache", "claude-docker", "locks")
        os.makedirs(locks)
        with open(os.path.join(locks, "stage-laslo.demo.lock"), "w") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            r = self.start()
        self.assertNotIn("key=", r.stdout)
        self.assertIn("a live box already has the key laslo.demo", r.stderr)
        self.assertEqual(self.calls(), [])

    def test_running_container_with_key_refuses(self):
        r = self.start(STUB_PS="abc123\n")
        self.assertNotIn("key=", r.stdout)
        self.assertIn("a running container already has the key", r.stderr)
        self.assertEqual(self.calls(), [])

    def test_crash_leftover_is_torn_down_then_registered(self):
        r = self.start(STUB_REGISTER="1,0")
        self.assertIn("key=laslo.demo", r.stdout)
        self.assertIn("crash leftover", r.stderr)
        self.assertEqual([c[0] for c in self.calls()],
                         ["register", "teardown", "register", "teardown"])

    def test_broker_refusal_fails_and_leaves_nothing_to_tear_down(self):
        r = self.start(STUB_REGISTER="2")
        self.assertNotIn("key=", r.stdout)
        self.assertIn("--stage demo: unknown project: nope", r.stderr)
        self.assertEqual(self.calls(), [["register", "laslo.demo", "demo"]])

    def watched(self):
        for _ in range(100):
            if os.path.exists(self.watch):
                with open(self.watch) as f:
                    return json.load(f)
            time.sleep(0.05)
        return None

    def test_missing_broker_refuses_naming_install(self):
        r = self.run_lib('stage_start /nonexistent/stage_broker.py /b k p || echo refused',
                         CLAUDE_DOCKER_DEV_ROOT="/dev-root")
        self.assertIn("refused", r.stdout)
        self.assertIn("no broker at /nonexistent/stage_broker.py", r.stderr)
        self.assertIn("python3 /dev-root/tools/stage-broker/stage_broker.py install", r.stderr)

    def test_start_spawns_detached_watch(self):
        # fd 8 open in the caller stands in for the key lock run.sh holds.
        r = self.run_lib(f'exec 8>"{self.tmp}/held"; '
                         f'stage_start "{self.broker}" /bus-dir laslo.demo demo')
        self.assertEqual(r.returncode, 0, r.stderr)
        w = self.watched()
        self.assertIsNotNone(w, "no watch was spawned")
        self.assertEqual(w["argv"], ["watch", "--idle-exit", "600"])
        self.assertEqual(w["bus"], "/bus-dir")
        self.assertFalse(w["fd8"], "watch inherited fd 8")
        self.assertFalse(w["stdin_tty"])
        if shutil.which("setsid"):
            self.assertTrue(w["own_session"])
        log = os.path.join(self.tmp, ".stage-broker", "watch.log")
        for _ in range(100):
            if os.path.exists(log) and os.path.getsize(log):
                break
            time.sleep(0.05)
        with open(log) as f:
            self.assertIn("watch log line", f.read())

    def test_refused_start_has_still_spawned_watch(self):
        # The watch goes out before the key checks; a spare one exits at once
        # (lock held) or on idle, so nothing leaks.
        r = self.start(STUB_PS="abc123\n")
        self.assertIn("a running container already has the key", r.stderr)
        self.assertIsNotNone(self.watched())

    def lookup(self, **env):
        return self.run_lib(f'p=$(stage_lookup "{self.broker}" /bus-dir /ws/demo) '
                            '&& echo "project=$p" || echo none', **env)

    def test_lookup_match_prints_project(self):
        r = self.lookup(STUB_LOOKUP="0:demo")
        self.assertIn("project=demo", r.stdout)
        self.assertEqual(r.stderr, "")
        self.assertEqual(self.calls(), [["lookup", "/ws/demo"]])

    def test_lookup_no_match_is_silent(self):
        r = self.lookup()
        self.assertIn("none", r.stdout)
        self.assertEqual(r.stderr, "")

    def test_lookup_several_or_bad_name_warns_once(self):
        for stub in ("2:demo\nother", "0:Bad/Name", "0:", "3:boom"):
            r = self.lookup(STUB_LOOKUP=stub)
            self.assertIn("none", r.stdout, stub)
            self.assertEqual(r.stderr.count("\n"), 1, (stub, r.stderr))
            self.assertIn("no stage: broker lookup for /ws/demo failed", r.stderr, stub)

    def test_lookup_without_broker_warns_naming_install(self):
        r = self.run_lib('stage_lookup /nonexistent/stage_broker.py /b /ws || echo none',
                         CLAUDE_DOCKER_DEV_ROOT="/dev-root")
        self.assertIn("none", r.stdout)
        self.assertEqual(r.stderr.count("\n"), 1, r.stderr)
        self.assertIn("stage_broker.py install", r.stderr)

    def auto(self, **env):
        return self.run_lib(
            f'if stage_start "{self.broker}" /bus-dir laslo.demo demo auto; '
            'then echo "key=$STAGE_KEY"; else echo unstaged; fi; '
            'stage_teardown', **env)

    def test_auto_registers_like_explicit(self):
        r = self.auto()
        self.assertIn("key=laslo.demo", r.stdout)
        self.assertEqual(self.calls(), [["register", "laslo.demo", "demo"],
                                        ["teardown", "laslo.demo"]])

    def test_auto_refusals_warn_once_and_release_the_lock(self):
        locks = os.path.join(self.tmp, ".cache", "claude-docker", "locks")
        os.makedirs(locks)
        lock = os.path.join(locks, "stage-laslo.demo.lock")
        for env, why in (({"STUB_PS": "abc\n"}, "a running container already has the key"),
                         ({"STUB_REGISTER": "2"}, "unknown project: nope")):
            if os.path.exists(self.log):
                os.remove(self.log)
            # The lock must be free once the shell is done refusing, while it
            # still runs: probe it from inside the same bash.
            r = self.run_lib(
                f'stage_start "{self.broker}" /bus-dir laslo.demo demo auto || echo unstaged; '
                f'python3 -c "import fcntl,sys; fcntl.flock(open(sys.argv[1],\'w\'), '
                f'fcntl.LOCK_EX|fcntl.LOCK_NB); print(\'lock-free\')" "{lock}"', **env)
            self.assertIn("unstaged", r.stdout, why)
            self.assertIn("lock-free", r.stdout, why)
            self.assertEqual(r.stderr.count("\n"), 1, (why, r.stderr))
            self.assertIn(f"no stage for demo: {why}", r.stderr)
            self.assertIn("launching without it", r.stderr)
            self.assertNotIn("teardown", [c[0] for c in self.calls()])

    def test_auto_held_lock_warns(self):
        locks = os.path.join(self.tmp, ".cache", "claude-docker", "locks")
        os.makedirs(locks)
        with open(os.path.join(locks, "stage-laslo.demo.lock"), "w") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            r = self.auto()
        self.assertIn("unstaged", r.stdout)
        self.assertIn("no stage for demo: a live box already has the key", r.stderr)
        self.assertEqual(self.calls(), [])

    def test_teardown_failure_reports_but_never_fails(self):
        r = self.start(STUB_TEARDOWN="1")
        self.assertEqual(r.returncode, 0)
        self.assertIn("stage teardown failed; run: stage_broker.py teardown laslo.demo", r.stderr)

    def test_teardown_without_start_is_a_noop(self):
        r = self.run_lib("stage_teardown")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.calls(), [])


class RunFlagTest(unittest.TestCase):
    """run.sh rejects a bad --stage before mounting, reading or launching anything."""

    def run_sh(self, *args):
        return subprocess.run(["bash", RUN, *args], capture_output=True, text=True,
                              env={**os.environ, "CLAUDE_DOCKER_BUS_DIR": ""})

    def test_bad_values_rejected(self):
        for args in (["--stage"], ["--stage="], ["--stage=Bad"], ["--stage", "-x"],
                     ["--stage", "a/b"]):
            r = self.run_sh(*args)
            self.assertEqual(r.returncode, 1, args)
            self.assertIn("--stage needs a project name", r.stderr, args)

    def test_no_stage_is_a_known_flag(self):
        r = self.run_sh("--no-stage", "--stage=Bad")
        self.assertEqual(r.returncode, 1)
        self.assertIn("--stage needs a project name", r.stderr)
        self.assertNotIn("unknown flag", r.stderr)

    def test_needs_mailbox(self):
        r = self.run_sh("--stage", "demo", tempfile.gettempdir())
        self.assertEqual(r.returncode, 1)
        self.assertIn("--stage needs the agent-bus mailbox", r.stderr)


RECORDING_DOCKER = """#!/bin/sh
printf '%s\\0' "$@" >> "$STUB_DOCKER_LOG"
printf '\\n' >> "$STUB_DOCKER_LOG"
exit 0
"""


class StageKeyLabelTest(unittest.TestCase):
    """run.sh labels a staged box with its key and an unstaged one with "" (spec 0017 REQ-1)."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        self.home = os.path.join(self.tmp, "home")
        self.bus = os.path.join(self.tmp, "root", ".agent-bus")
        self.ws = os.path.join(self.tmp, "root", "grp", "demo")
        for d in (self.bin, os.path.join(self.home, ".claude"), self.bus, self.ws):
            os.makedirs(d)
        self.broker = os.path.join(self.tmp, "stage_broker.py")
        for path, text in ((self.broker, BROKER),
                           (os.path.join(self.bin, "docker"), RECORDING_DOCKER)):
            with open(path, "w") as f:
                f.write(text)
            os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC)
        self.docker_log = os.path.join(self.tmp, "docker.log")

    def labels(self, *args, **env):
        e = {"PATH": f"{self.bin}:/usr/bin:/bin", "HOME": self.home, "TERM": "dumb",
             "CLAUDE_DOCKER_BUS_DIR": self.bus, "STUB_DOCKER_LOG": self.docker_log,
             "STUB_LOG": os.path.join(self.tmp, "calls.json"),
             "STUB_WATCH": os.path.join(self.tmp, "watch.json"), **env}
        r = subprocess.run(["bash", RUN, *args, self.ws], env=e, stdin=subprocess.DEVNULL,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(self.docker_log) as f:
            runs = [l.split("\0")[:-1] for l in f.read().split("\n")]
        argv = next(a for a in runs if a and a[0] == "run")
        return [argv[i + 1] for i, a in enumerate(argv[:-1]) if a == "--label"]

    def test_staged_box_carries_its_key(self):
        labels = self.labels("--stage", "demo", CLAUDE_DOCKER_STAGE_BROKER=self.broker)
        self.assertIn("claude-docker.stage-key=grp.demo", labels)
        self.assertIn("claude-docker.bus-key=grp.demo", labels)

    def test_unstaged_box_has_an_empty_key(self):
        labels = self.labels()
        self.assertIn("claude-docker.stage-key=", labels)
        self.assertIn("claude-docker.bus-key=grp.demo", labels)


if __name__ == "__main__":
    unittest.main()
