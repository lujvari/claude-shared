"""Tests for hooks/idle-handoff.py (spec 0022).

Run: cd hooks && python3 test_idle_handoff.py
"""

import importlib.util
import io
import json
from datetime import datetime, timezone
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("idle_handoff", HERE / "idle-handoff.py")
ih = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ih)


def transcript(path, tokens, sidechain_after=None):
    lines = [
        {"type": "user", "message": {"content": "hi"}},
        {"type": "assistant", "message": {"usage": {
            "input_tokens": 2, "cache_read_input_tokens": tokens - 2,
            "cache_creation_input_tokens": 0}}},
    ]
    if sidechain_after is not None:
        lines.append({"type": "assistant", "isSidechain": True, "message": {
            "usage": {"input_tokens": sidechain_after}}})
    Path(path).write_text("\n".join(json.dumps(l) for l in lines) + "\n")


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.repo = self.tmp / "repo"
        self.repo.mkdir()
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        self.tr = self.tmp / "t.jsonl"
        transcript(self.tr, 150_000)
        env = {"CLAUDE_IDLE_HANDOFF_STATE": str(self.tmp / "state"),
               "CLAUDE_IDLE_HANDOFF_SECONDS": "0.3",
               "CLAUDE_IDLE_HANDOFF_POLL": "0.05"}
        p = mock.patch.dict(os.environ, env)
        p.start()
        self.addCleanup(p.stop)
        self.proc = "box-123-456"
        p2 = mock.patch.object(ih, "claude_process", lambda: self.proc)
        p2.start()
        self.addCleanup(p2.stop)

    def hook(self, **kw):
        d = {"session_id": "s1", "cwd": str(self.repo),
             "transcript_path": str(self.tr)}
        d.update(kw)
        return d

    def run_cmd(self, name, hook):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            rc = ih.COMMANDS[name](hook)
        return rc, out.getvalue(), err.getvalue()

    def stop_in_thread(self, hook):
        res = {}
        def go():
            res["r"] = self.run_cmd("stop", hook)
        t = threading.Thread(target=go)
        t.start()
        return t, res

    def handoff(self, text="next: do X", age=0):
        p = self.repo / ".claude" / "last-handoff.md"
        p.parent.mkdir(exist_ok=True)
        p.write_text(text)
        if age:
            t = time.time() - age
            os.utime(p, (t, t))
        return p


class StopTest(Base):
    def test_fires_once_with_prompt_on_stderr(self):
        rc, _, err = self.run_cmd("stop", self.hook())
        self.assertEqual(rc, 2)
        self.assertIn("unattended idle handoff", err)
        self.assertIn(".claude/last-handoff.md", err)
        # The woken turn ends with another Stop: no second wake.
        rc2, _, err2 = self.run_cmd("stop", self.hook())
        self.assertEqual((rc2, err2), (0, ""))

    def test_rearmed_by_prompt(self):
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)
        self.run_cmd("prompt", self.hook(prompt="carry on"))
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)

    def test_wake_turn_prompt_does_not_rearm(self):
        rc, _, err = self.run_cmd("stop", self.hook())
        self.assertEqual(rc, 2)
        wake = ("<task-notification>\n<summary>Stop hook feedback</summary>"
                "\n</task-notification>\n<system-reminder>\nStop hook "
                "blocking error from command \"Stop\": " + err)
        self.run_cmd("prompt", self.hook(prompt=wake))
        self.assertFalse(ih.proj_path(self.repo).exists())
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 0)
        out = self.run_cmd("guard", self.hook(
            tool_name="Bash", tool_input={"command": "git commit -m x"}))[1]
        self.assertIn("deny", out)

    def test_wake_turn_custom_prompt(self):
        with mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_PROMPT": "custom"}):
            self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)
        self.run_cmd("prompt", self.hook(prompt="custom"))
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 0)

    def test_small_context_no_wake(self):
        transcript(self.tr, 20_000)
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 0)

    def test_threshold_from_env(self):
        transcript(self.tr, 20_000)
        with mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_MIN_TOKENS": "10000"}):
            self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)

    def test_sidechain_usage_ignored(self):
        transcript(self.tr, 150_000, sidechain_after=5)
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)

    def test_unreadable_transcript_no_wake(self):
        self.tr.write_text("not json\n")
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 0)
        self.assertEqual(
            self.run_cmd("stop", self.hook(transcript_path=str(self.tmp / "nope")))[0], 0)

    def test_fresh_handoff_no_wake(self):
        self.run_cmd("prompt", self.hook(prompt="x"))
        time.sleep(0.02)
        self.handoff()
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 0)

    def test_old_handoff_still_wakes(self):
        self.handoff(age=3600)
        self.run_cmd("prompt", self.hook(prompt="x"))
        self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)

    def test_prompt_cancels_pending_wait(self):
        with mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_SECONDS": "1"}):
            t, res = self.stop_in_thread(self.hook())
            time.sleep(0.2)
            self.run_cmd("prompt", self.hook(prompt="back"))
            t.join(3)
        self.assertEqual(res["r"][0], 0)

    def test_start_cancels_pending_wait(self):
        with mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_SECONDS": "1"}):
            t, res = self.stop_in_thread(self.hook())
            time.sleep(0.2)
            self.run_cmd("start", self.hook(session_id="s2", source="clear"))
            t.join(3)
        self.assertEqual(res["r"][0], 0)

    def test_newer_stop_retires_older_waiter(self):
        with mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_SECONDS": "1"}):
            t, res = self.stop_in_thread(self.hook())
            time.sleep(0.2)
            t2, res2 = self.stop_in_thread(self.hook())
            t.join(3)
            t2.join(3)
        self.assertEqual(res["r"][0], 0)
        self.assertEqual(res2["r"][0], 2)

    def test_other_process_does_not_cancel(self):
        with mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_SECONDS": "0.6"}):
            t, res = self.stop_in_thread(self.hook())
            time.sleep(0.2)
            with mock.patch.object(ih, "claude_process", lambda: "other-1-2"):
                self.run_cmd("prompt", self.hook(session_id="zz", prompt="x"))
            t.join(3)
        self.assertEqual(res["r"][0], 2)

    def test_no_proc_fallback_new_session_for_cwd_cancels(self):
        with mock.patch.object(ih, "claude_process", lambda: None), \
                mock.patch.dict(os.environ, {"CLAUDE_IDLE_HANDOFF_SECONDS": "1"}):
            t, res = self.stop_in_thread(self.hook())
            time.sleep(0.2)
            # /clear on Windows: a new session_id, so a new key; only the
            # newest-session-for-cwd record can retire the old waiter.
            self.run_cmd("start", self.hook(session_id="s2", source="clear"))
            t.join(3)
        self.assertEqual(res["r"][0], 0)

    def test_no_proc_fallback_fires(self):
        with mock.patch.object(ih, "claude_process", lambda: None):
            self.assertEqual(self.run_cmd("stop", self.hook())[0], 2)

    def test_wake_writes_exclude(self):
        self.run_cmd("stop", self.hook())
        exclude = (self.repo / ".git" / "info" / "exclude").read_text()
        self.assertIn(ih.EXCLUDE_LINE, exclude.splitlines())


class StartTest(Base):
    def test_fresh_handoff_injected_and_moved(self):
        self.run_cmd("prompt", self.hook(prompt="x"))
        time.sleep(0.02)
        self.handoff("next: do X")
        rc, out, _ = self.run_cmd("start", self.hook(session_id="s2", source="clear"))
        self.assertEqual(rc, 0)
        ctx = json.loads(out)["hookSpecificOutput"]
        self.assertEqual(ctx["hookEventName"], "SessionStart")
        self.assertIn("next: do X", ctx["additionalContext"])
        self.assertFalse((self.repo / ".claude/last-handoff.md").exists())
        self.assertEqual((self.repo / ".claude/last-handoff.used.md").read_text(),
                         "next: do X")

    def test_startup_also_injects(self):
        self.handoff()
        _, out, _ = self.run_cmd("start", self.hook(source="startup"))
        self.assertIn("additionalContext", out)

    def test_stale_handoff_moved_aside(self):
        self.handoff(age=600)
        self.run_cmd("prompt", self.hook(prompt="kept going"))
        rc, out, _ = self.run_cmd("start", self.hook(source="startup"))
        self.assertEqual((rc, out), (0, ""))
        self.assertTrue((self.repo / ".claude/last-handoff.stale.md").exists())
        self.assertFalse((self.repo / ".claude/last-handoff.md").exists())

    def test_clear_prompt_does_not_make_handoff_stale(self):
        for prompt in ("/clear", "/clear  ",
                       "<command-name>/clear</command-name>\n"
                       "<command-message>clear</command-message>\n"
                       "<command-args></command-args>"):
            with self.subTest(prompt=prompt):
                self.handoff(age=60)
                self.run_cmd("prompt", self.hook(prompt=prompt))
                _, out, _ = self.run_cmd("start", self.hook(source="clear"))
                self.assertIn("additionalContext", out)

    def test_clear_lookalike_is_a_prompt(self):
        self.handoff(age=60)
        self.run_cmd("prompt", self.hook(prompt="/clearly not"))
        _, out, _ = self.run_cmd("start", self.hook(source="clear"))
        self.assertEqual(out, "")

    def test_resume_and_compact_leave_file(self):
        p = self.handoff()
        for src in ("resume", "compact"):
            rc, out, _ = self.run_cmd("start", self.hook(source=src))
            self.assertEqual((rc, out), (0, ""))
        self.assertTrue(p.exists())

    def test_git_status_stays_clean(self):
        self.run_cmd("start", self.hook(source="startup"))
        self.handoff()
        (self.repo / ".claude" / "last-handoff.used.md").write_text("x")
        st = subprocess.run(["git", "-C", str(self.repo), "status", "--porcelain"],
                            capture_output=True, text=True, check=True).stdout
        self.assertEqual(st, "")
        self.run_cmd("start", self.hook(source="resume"))
        lines = (self.repo / ".git/info/exclude").read_text().splitlines()
        self.assertEqual(lines.count(ih.EXCLUDE_LINE), 1)

    def test_outside_git_uses_cwd(self):
        plain = self.tmp / "plain"
        (plain / ".claude").mkdir(parents=True)
        (plain / ".claude/last-handoff.md").write_text("h")
        _, out, _ = self.run_cmd("start", self.hook(cwd=str(plain), source="startup"))
        self.assertIn("additionalContext", out)
        self.assertTrue((plain / ".claude/last-handoff.used.md").exists())


class GuardTest(Base):
    def guard(self, command):
        return self.run_cmd("guard", self.hook(
            tool_name="Bash", tool_input={"command": command}))[1]

    def test_allows_when_not_fired(self):
        self.assertEqual(self.guard("git commit -m x"), "")

    def test_denies_commit_and_push_after_wake(self):
        self.run_cmd("stop", self.hook())
        for c in ("git commit -qm x", "git -C /r push origin main",
                  "cd x && git add . && git commit -m y"):
            out = self.guard(c)
            self.assertEqual(
                json.loads(out)["hookSpecificOutput"]["permissionDecision"], "deny", c)
        self.assertEqual(self.guard("git status"), "")
        self.assertEqual(self.guard("ls .claude"), "")

    def test_denies_powershell_tool_after_wake(self):
        self.run_cmd("stop", self.hook())
        out = self.run_cmd("guard", self.hook(
            tool_name="PowerShell",
            tool_input={"command": "Set-Location C:\\dev; git commit -m x"}))[1]
        self.assertEqual(
            json.loads(out)["hookSpecificOutput"]["permissionDecision"], "deny")
        out = self.run_cmd("guard", self.hook(
            tool_name="Write", tool_input={"command": "git commit"}))[1]
        self.assertEqual(out, "")

    def test_prompt_lifts_guard(self):
        self.run_cmd("stop", self.hook())
        self.run_cmd("prompt", self.hook(prompt="go ahead"))
        self.assertEqual(self.guard("git push"), "")


class TagsTest(Base):
    def tags(self, **status):
        return self.run_cmd("tags", status)[1]

    def test_cold_and_handoff(self):
        t = time.time() - 4000
        os.utime(self.tr, (t, t))
        self.handoff()
        out = self.tags(transcript_path=str(self.tr),
                        workspace={"current_dir": str(self.repo)})
        self.assertEqual(out, f"{ih.CYAN}cold{ih.RESET} {ih.GREEN}handoff ready{ih.RESET}")

    def test_warm_no_handoff_prints_nothing(self):
        self.assertEqual(self.tags(transcript_path=str(self.tr), cwd=str(self.repo)), "")

    def stamp(self, *entries):
        self.tr.write_text("".join(json.dumps(e) + "\n" for e in entries))

    def iso(self, ago):
        return datetime.fromtimestamp(time.time() - ago, timezone.utc) \
            .isoformat().replace("+00:00", "Z")

    def test_cold_from_last_response_not_mtime(self):
        # A later away_summary write touches the file but not the cache.
        self.stamp({"type": "assistant", "timestamp": self.iso(4000)},
                   {"type": "system", "subtype": "away_summary",
                    "timestamp": self.iso(10)})
        self.assertEqual(self.tags(transcript_path=str(self.tr)),
                         f"{ih.CYAN}cold{ih.RESET}")

    def test_recent_response_is_warm_despite_old_mtime(self):
        self.stamp({"type": "assistant", "timestamp": self.iso(30)})
        t = time.time() - 4000
        os.utime(self.tr, (t, t))
        self.assertEqual(self.tags(transcript_path=str(self.tr)), "")

    def test_sidechain_response_does_not_warm(self):
        self.stamp({"type": "assistant", "timestamp": self.iso(4000)},
                   {"type": "assistant", "isSidechain": True,
                    "timestamp": self.iso(10)})
        self.assertEqual(self.tags(transcript_path=str(self.tr)),
                         f"{ih.CYAN}cold{ih.RESET}")

    def test_bad_timestamp_falls_back_to_mtime(self):
        self.stamp({"type": "assistant", "timestamp": "yesterday"})
        t = time.time() - 4000
        os.utime(self.tr, (t, t))
        self.assertEqual(self.tags(transcript_path=str(self.tr)),
                         f"{ih.CYAN}cold{ih.RESET}")

    def test_missing_transcript_not_cold(self):
        self.assertEqual(self.tags(transcript_path=str(self.tmp / "nope")), "")


class MainTest(unittest.TestCase):
    def run_main(self, args, stdin):
        return subprocess.run([sys.executable, str(HERE / "idle-handoff.py"), *args],
                              input=stdin, capture_output=True, text=True)

    def test_garbage_stdin_fails_open(self):
        for cmd in ("stop", "prompt", "start", "guard", "tags"):
            r = self.run_main([cmd], "{not json")
            self.assertEqual(r.returncode, 0, cmd)
            self.assertEqual(r.stdout, "", cmd)

    def test_unknown_subcommand_is_not_a_wake(self):
        self.assertEqual(self.run_main(["watch"], "{}").returncode, 0)
        self.assertEqual(self.run_main([], "{}").returncode, 0)


if __name__ == "__main__":
    unittest.main()
