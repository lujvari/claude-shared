"""Tests for claude_auth_sync.py. Fake credentials only, in temp dirs.

Run: python3 -m unittest lib/test_claude_auth_sync.py
"""

import fcntl
import json
import os
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "claude_auth_sync.py")
sys.path.insert(0, HERE)
import claude_auth_sync as cas  # noqa: E402

MARKER = "SECRET-MARKER-9f3a1c"


def doc(n):
    return json.dumps({"token": "%s-%s" % (MARKER, n)}).encode()


class SyncTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.host = os.path.join(self.tmp, "host", ".credentials.json")
        self.stdir = os.path.join(self.tmp, "cache", "claude-auth")
        self.staging = os.path.join(self.stdir, ".credentials.json")
        os.makedirs(os.path.dirname(self.host))

    def put(self, path, data, mtime=None):
        with open(path, "wb") as f:
            f.write(data)
        if mtime:
            os.utime(path, (mtime, mtime))

    def get(self, path):
        with open(path, "rb") as f:
            return f.read()

    def cli(self, *args, **kw):
        return subprocess.run([sys.executable, SCRIPT] + list(args),
                              capture_output=True, text=True, timeout=10, **kw)

    def seeded(self, data=None):
        self.put(self.host, data or doc(1))
        r = self.cli("seed", self.host, self.staging)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_seed_creates_staging(self):
        self.put(self.host, doc(1))
        r = self.cli("seed", self.host, self.staging)
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.get(self.staging), doc(1))
        self.assertEqual(stat.S_IMODE(os.stat(self.staging).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(self.stdir).st_mode), 0o700)

    def test_seed_chmods_existing_dir(self):
        os.makedirs(self.stdir, mode=0o755)
        os.chmod(self.stdir, 0o755)
        self.seeded()
        self.assertEqual(stat.S_IMODE(os.stat(self.stdir).st_mode), 0o700)

    def test_seed_missing_host(self):
        r = self.cli("seed", self.host, self.staging)
        self.assertEqual(r.returncode, 1)
        self.assertIn(self.host, r.stderr)
        self.assertEqual(len(r.stderr.strip().splitlines()), 1)
        self.assertFalse(os.path.exists(self.staging))

    def test_seed_existing_staging_runs_pass(self):
        self.seeded()
        self.put(self.host, doc(2))
        r = self.cli("seed", self.host, self.staging)
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.get(self.staging), doc(2))

    def test_in_sync(self):
        self.seeded()
        self.assertEqual(cas.sync_pass(self.host, self.staging), "in-sync")

    def test_host_only_changed(self):
        self.seeded()
        self.put(self.host, doc(2))
        self.assertEqual(cas.sync_pass(self.host, self.staging), "host->staging")
        self.assertEqual(self.get(self.staging), doc(2))
        self.assertEqual(cas.sync_pass(self.host, self.staging), "in-sync")

    def test_staging_only_changed(self):
        self.seeded()
        self.put(self.staging, doc(3))
        self.assertEqual(cas.sync_pass(self.host, self.staging), "staging->host")
        self.assertEqual(self.get(self.host), doc(3))

    def test_both_changed_newer_wins(self):
        self.seeded()
        now = time.time()
        self.put(self.host, doc(2), now - 100)
        self.put(self.staging, doc(3), now)
        self.assertEqual(cas.sync_pass(self.host, self.staging), "staging->host")
        self.assertEqual(self.get(self.host), doc(3))
        self.put(self.host, doc(4), now + 100)
        self.put(self.staging, doc(5), now)
        self.assertEqual(cas.sync_pass(self.host, self.staging), "host->staging")
        self.assertEqual(self.get(self.staging), doc(4))

    def test_invalid_json_skipped_state_unchanged(self):
        self.seeded()
        last_before = self.get(os.path.join(self.stdir, "last"))
        self.put(self.host, b'{"token": "' + MARKER.encode())
        self.assertEqual(cas.sync_pass(self.host, self.staging), "skipped-invalid")
        self.assertEqual(self.get(self.staging), doc(1))
        self.assertEqual(self.get(os.path.join(self.stdir, "last")), last_before)

    def test_missing_host_untouched(self):
        self.seeded()
        os.unlink(self.host)
        self.put(self.staging, doc(2))
        self.assertEqual(cas.sync_pass(self.host, self.staging), "host-missing")
        self.assertEqual(self.get(self.staging), doc(2))
        self.assertFalse(os.path.exists(self.host))

    def test_inode_unchanged(self):
        self.seeded()
        hi, si = os.stat(self.host).st_ino, os.stat(self.staging).st_ino
        self.put(self.host, doc(2))
        cas.sync_pass(self.host, self.staging)
        self.put(self.staging, doc(3))
        cas.sync_pass(self.host, self.staging)
        self.assertEqual(os.stat(self.host).st_ino, hi)
        self.assertEqual(os.stat(self.staging).st_ino, si)
        self.assertEqual(self.get(self.host), doc(3))

    def test_lock_serializes(self):
        self.seeded()
        self.put(self.host, doc(2))
        fd = os.open(os.path.join(self.stdir, "lock"), os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        try:
            code = ("import sys; sys.path.insert(0, %r); import claude_auth_sync as c; "
                    "c.sync_pass(%r, %r)" % (HERE, self.host, self.staging))
            p = subprocess.Popen([sys.executable, "-c", code])
            time.sleep(0.5)
            self.assertIsNone(p.poll(), "pass did not wait for the lock")
            self.assertEqual(self.get(self.staging), doc(1))
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        self.assertEqual(p.wait(timeout=5), 0)
        self.assertEqual(self.get(self.staging), doc(2))

    def test_loop_propagates_and_exits_on_sigterm(self):
        self.seeded()
        p = subprocess.Popen([sys.executable, SCRIPT, "loop", self.host, self.staging,
                              "--interval", "0.2"],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            time.sleep(0.3)
            self.put(self.host, doc(2))
            deadline = time.time() + 1.5
            while time.time() < deadline and self.get(self.staging) != doc(2):
                time.sleep(0.05)
            self.assertEqual(self.get(self.staging), doc(2))
        finally:
            p.send_signal(signal.SIGTERM)
        out, err = p.communicate(timeout=5)
        self.assertEqual(p.returncode, 0)
        self.assertNotIn(MARKER, out + err)

    def test_loop_survives_errors_and_dedups(self):
        self.seeded()
        os.chmod(self.staging, 0o400)  # open for write fails (unless root)
        if os.access(self.staging, os.W_OK):
            self.skipTest("running as root; cannot force a write error")
        self.put(self.host, doc(2))
        p = subprocess.Popen([sys.executable, SCRIPT, "loop", self.host, self.staging,
                              "--interval", "0.1"],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        time.sleep(0.8)
        self.assertIsNone(p.poll())
        p.send_signal(signal.SIGTERM)
        out, err = p.communicate(timeout=5)
        self.assertEqual(len(err.strip().splitlines()), 1)
        self.assertNotIn(MARKER, out + err)

    def test_no_output_contains_content(self):
        self.put(self.host, b'{"token": "' + MARKER.encode())  # invalid on purpose
        r = self.cli("seed", self.host, self.staging)
        self.assertNotIn(MARKER, r.stdout + r.stderr)
        self.put(self.host, doc(1))
        r = self.cli("seed", self.host, self.staging)
        self.assertNotIn(MARKER, r.stdout + r.stderr)
        self.put(self.host, b'{"token": "' + MARKER.encode())
        cas.sync_pass(self.host, self.staging)
        os.unlink(self.host)
        r = self.cli("seed", self.host, self.staging)
        self.assertNotIn(MARKER, r.stdout + r.stderr)

    def test_loop_exits_when_parent_dies(self):
        # run.sh killed with -9 never runs its EXIT trap; the loop must not
        # outlive it. The sh parent exits at once, orphaning the loop.
        self.put(self.host, b'{"a": 1}')
        subprocess.run([sys.executable, SCRIPT, "seed", self.host, self.staging], check=True)
        pidfile = os.path.join(self.tmp, "pid")
        subprocess.run(["sh", "-c", '"$0" "$1" loop "$2" "$3" --interval 0.1 '
                        '</dev/null >/dev/null 2>&1 & echo $! > "$4"; sleep 0.3',
                        sys.executable, SCRIPT, self.host, self.staging, pidfile], check=True)
        pid = int(open(pidfile).read())
        for _ in range(40):
            try:
                with open("/proc/%d/stat" % pid) as f:
                    state = f.read().rsplit(")", 1)[1].split()[0]
            except FileNotFoundError:
                return
            if state == "Z":  # exited; reaping is up to whoever adopted it
                return
            time.sleep(0.05)
        os.kill(pid, signal.SIGKILL)
        self.fail("loop still running after its parent exited")


if __name__ == "__main__":
    unittest.main()
