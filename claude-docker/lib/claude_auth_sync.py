#!/usr/bin/env python3
"""Keep the host Claude credentials file and a staging copy in sync.

    claude_auth_sync.py seed HOST STAGING
    claude_auth_sync.py loop HOST STAGING [--interval 5]

Copies are written in place (same inode), never renamed, so a bind mount of
STAGING stays live. State (`last`, `lock`) sits next to STAGING and holds only
a sha256 digest, never content. Nothing here prints file content.
"""

import argparse
import fcntl
import hashlib
import json
import os
import signal
import sys
import time


def _hash(b):
    return hashlib.sha256(b).hexdigest()


def _read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None


def _valid_json(b):
    try:
        json.loads(b)
        return True
    except ValueError:
        return False


def _write_in_place(dst, data, create=False):
    flags = os.O_WRONLY | os.O_TRUNC
    if create:
        flags |= os.O_CREAT
    fd = os.open(dst, flags, 0o600)
    try:
        view = memoryview(data)
        while view:
            n = os.write(fd, view)
            view = view[n:]
        os.fsync(fd)
    finally:
        os.close(fd)


def _write_state(path, digest):
    fd = os.open(path, os.O_WRONLY | os.O_TRUNC | os.O_CREAT, 0o600)
    try:
        os.write(fd, digest.encode())
    finally:
        os.close(fd)


class _Lock:
    def __init__(self, staging):
        self.path = os.path.join(os.path.dirname(os.path.abspath(staging)), "lock")

    def __enter__(self):
        self.fd = os.open(self.path, os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(self.fd, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        os.close(self.fd)  # closing releases the flock


def _last_path(staging):
    return os.path.join(os.path.dirname(os.path.abspath(staging)), "last")


def _pass_locked(host, staging):
    hb = _read(host)
    if hb is None:
        return "host-missing"
    sb = _read(staging)
    lp = _last_path(staging)
    h = _hash(hb)
    if sb is None:
        return "staging-missing"
    s = _hash(sb)
    if h == s:
        _write_state(lp, h)
        return "in-sync"
    last = _read(lp)
    last = last.decode("ascii", "replace").strip() if last is not None else None
    host_changed = h != last
    staging_changed = s != last
    if host_changed and staging_changed:
        to_staging = os.stat(host).st_mtime_ns >= os.stat(staging).st_mtime_ns
    else:
        to_staging = host_changed
    src, dst, data = (hb, staging, hb) if to_staging else (sb, host, sb)
    if not _valid_json(src):
        return "skipped-invalid"
    _write_in_place(dst, data)
    _write_state(lp, _hash(data))
    return "host->staging" if to_staging else "staging->host"


def sync_pass(host, staging):
    with _Lock(staging):
        return _pass_locked(host, staging)


def seed(host, staging):
    hb = _read(host)
    if hb is None:
        raise FileNotFoundError(host)
    d = os.path.dirname(os.path.abspath(staging))
    os.makedirs(d, mode=0o700, exist_ok=True)
    os.chmod(d, 0o700)
    with _Lock(staging):
        if _read(staging) is None:
            _write_in_place(staging, hb, create=True)
            _write_state(_last_path(staging), _hash(hb))
            return "seeded"
        return _pass_locked(host, staging)


def loop(host, staging, interval):
    stop = []
    signal.signal(signal.SIGTERM, lambda *a: stop.append(1))
    signal.signal(signal.SIGINT, lambda *a: stop.append(1))
    last_msg = None
    parent = os.getppid()
    while not stop and os.getppid() == parent:  # exit if run.sh dies (kill -9)
        try:
            sync_pass(host, staging)
        except Exception as e:  # never exit on a pass error
            msg = "%s" % type(e).__name__
            if isinstance(e, OSError):
                msg += ": errno %s on %s" % (e.errno, e.filename)
            if msg != last_msg:
                print("claude-auth-sync: " + msg, file=sys.stderr, flush=True)
                last_msg = msg
        deadline = time.monotonic() + interval
        while not stop and time.monotonic() < deadline:
            time.sleep(min(0.05, max(0, deadline - time.monotonic())))
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(prog="claude_auth_sync")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("seed", "loop"):
        sp = sub.add_parser(name)
        sp.add_argument("host")
        sp.add_argument("staging")
        if name == "loop":
            sp.add_argument("--interval", type=float, default=5)
    a = p.parse_args(argv)
    if a.cmd == "seed":
        if not os.path.exists(a.host):
            print("claude-auth-sync: host credentials file not found: %s" % a.host,
                  file=sys.stderr)
            return 1
        try:
            seed(a.host, a.staging)
        except Exception as e:
            print("claude-auth-sync: seed failed: %s" % type(e).__name__, file=sys.stderr)
            return 1
        return 0
    return loop(a.host, a.staging, a.interval)


if __name__ == "__main__":
    sys.exit(main())
