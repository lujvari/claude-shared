"""Tests for run-guard.py. Run: python3 -m unittest test_run_guard (from this
directory), or `python3 test_run_guard.py`."""

import importlib.util
import io
import json
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("run_guard", os.path.join(_here, "run-guard.py"))
guard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(guard)

TASKS = """# Run r1 — Test

Run-ready: yes · Base: main · Branch: run/r1 · Integrate: merge

## Tasks

### T1 — first
- Status: {t1}
- Depends: —

### T2 — second
- Status: {t2}
- Depends: T1

### T3 — third
- Status: {t3}
- Depends: —

## Log
{log}
"""


class Bash(unittest.TestCase):
    def deny(self, cmds, subagent=False):
        for c in cmds:
            with self.subTest(cmd=c):
                self.assertIsNotNone(guard.check_bash(c, subagent))

    def allow(self, cmds, subagent=False):
        for c in cmds:
            with self.subTest(cmd=c):
                self.assertIsNone(guard.check_bash(c, subagent))

    def test_probe(self):
        self.deny(["echo run-guard-probe", "echo 'run-guard-probe'"])

    def test_outward_denied_for_everyone(self):
        cmds = [
            "git push", "git push origin main", "git -C /repo push", "git -c a=b push",
            "git remote add x y", "glab mr create", "gh pr create", "curl https://x",
            "wget x", "ssh host", "scp a b:", "rsync a b:", "npm publish",
            "cd x && git push", "git status; git push", "git status\ngit push",
            "FOO=1 git push", "sudo git push", "env A=b curl x", "/usr/bin/git push",
            "git.exe push", "timeout 30 curl x", "echo x | xargs curl",
            "bash -c 'git push'", "sh -lc \"curl x\"", "echo \"$(curl x)\"", "echo `curl x`",
            "eval git push",
        ]
        self.deny(cmds)
        self.deny(cmds, subagent=True)

    def test_history_denied_for_subagents_only(self):
        cmds = ["git commit -m x", "git switch -c b", "git checkout main", "git branch -D x",
                "git merge x", "git reset --hard", "git worktree add p", "git rebase main",
                "git -C ../main commit -am x"]
        self.deny(cmds, subagent=True)
        self.allow(cmds, subagent=False)

    def test_listing_forms_allowed_for_subagents(self):
        self.allow(["git branch", "git branch -a", "git branch --show-current",
                    "git branch --list 'run/*'", "git branch --contains HEAD", "git tag",
                    "git tag -l 'v*'", "git worktree list", "git -C /x worktree list"],
                   subagent=True)
        self.deny(["git branch new", "git branch -D x", "git branch -m a b", "git tag v1",
                   "git tag -a v1 -m x", "git tag -d v1", "git worktree add p",
                   "git worktree remove p"], subagent=True)

    def test_ordinary_commands_allowed(self):
        self.allow([
            "git status", "git diff --cached", "git add -A", "git log --oneline -3",
            "uv run mkdocs build --strict", "python3 -m pytest", "ls -la",
            "echo 'gh is a tool'", "grep -n publish README.md", "cat x 2>&1 | head",
        ], subagent=True)
        self.allow([
            "git commit -m 'do not git push yet'",
            "git commit -F - <<'EOF'\nnever curl or git push here\nEOF\ngit status",
            "git merge --squash run/r1-T1",
        ])


class State(unittest.TestCase):
    def test_ready_respects_dependencies(self):
        ready, unfinished, streak, _, _ = guard.run_state(
            TASKS.format(t1="blocked", t2="todo", t3="todo", log=""))
        self.assertEqual(ready, ["T3"])
        self.assertFalse(streak)

    def test_doing_counts_as_unfinished(self):
        ready, unfinished, _, _, _ = guard.run_state(
            TASKS.format(t1="doing", t2="todo", t3="done", log=""))
        self.assertEqual((ready, unfinished), ([], ["T1"]))

    def test_streak_only_since_last_run_start(self):
        old = "- a run-start\n- a T1 blocked\n- a T2 blocked\n- a T3 blocked\n"
        _, _, streak, _, _ = guard.run_state(TASKS.format(t1="todo", t2="todo", t3="todo", log=old))
        self.assertTrue(streak)
        resumed = old + "- b run-start\n- b T4 blocked\n"
        _, _, streak, _, _ = guard.run_state(
            TASKS.format(t1="todo", t2="todo", t3="todo", log=resumed))
        self.assertFalse(streak)

    def test_streak_broken_by_done(self):
        log = "- run-start\n- T1 blocked\n- T2 done\n- T3 blocked\n- T4 blocked\n"
        _, _, streak, _, _ = guard.run_state(TASKS.format(t1="todo", t2="todo", t3="todo", log=log))
        self.assertFalse(streak)


class Hook(unittest.TestCase):
    """End to end through main() against a temporary project."""

    def setUp(self):
        self.root = os.path.realpath(tempfile.mkdtemp())
        self.runs = os.path.join(self.root, ".claude", "runs")
        os.makedirs(self.runs)
        self.wt = os.path.join(self.root, ".runs", "r1-T1")
        os.makedirs(self.wt)
        self.env = mock.patch.dict(os.environ, {"CLAUDE_PROJECT_DIR": self.root,
                                                "RUN_NOTIFY_URL": "", "HOME": self.root,
                                                "USERPROFILE": self.root})
        self.env.start()
        self.write_tasks("todo", "todo", "todo", "- run-start")

    def tearDown(self):
        self.env.stop()
        shutil.rmtree(self.root, ignore_errors=True)

    def write_marker(self, session="s1"):
        with open(os.path.join(self.runs, "ACTIVE"), "w") as f:
            json.dump({"id": "r1", "session_id": session, "worktrees": [".runs/r1-T1"],
                       "transcript_path": "/t/main.jsonl"}, f)

    def write_tasks(self, t1, t2, t3, log):
        with open(os.path.join(self.runs, "r1.tasks.md"), "w", encoding="utf-8") as f:
            f.write(TASKS.format(t1=t1, t2=t2, t3=t3, log=log))

    def run_hook(self, **data):
        data.setdefault("session_id", "s1")
        data.setdefault("cwd", self.root)
        out = io.StringIO()
        with mock.patch.object(sys, "stdin", io.StringIO(json.dumps(data))), \
                mock.patch.object(sys, "stdout", out):
            guard.main()
        return json.loads(out.getvalue()) if out.getvalue().strip() else None

    def pre(self, tool, tool_input, **kw):
        out = self.run_hook(hook_event_name="PreToolUse", tool_name=tool,
                            tool_input=tool_input, **kw)
        return out["hookSpecificOutput"]["permissionDecision"] if out else "allow"

    def test_inactive_without_marker(self):
        self.assertEqual(self.pre("Bash", {"command": "git push"}), "allow")

    def test_inactive_for_other_session(self):
        self.write_marker("someone-else")
        self.assertEqual(self.pre("Bash", {"command": "echo run-guard-probe"}), "allow")
        self.assertEqual(self.run_hook(hook_event_name="Stop"), None)

    def test_probe_claims_pending_marker(self):
        self.write_marker("pending")
        self.assertEqual(self.pre("Bash", {"command": "git push"}), "allow")
        self.assertEqual(self.pre("Bash", {"command": "echo run-guard-probe"}), "deny")
        with open(os.path.join(self.runs, "ACTIVE")) as f:
            self.assertEqual(json.load(f)["session_id"], "s1")
        self.assertEqual(self.pre("Bash", {"command": "git push"}), "deny")

    def test_subagent_cannot_claim(self):
        self.write_marker("pending")
        self.assertEqual(self.pre("Bash", {"command": "echo run-guard-probe"},
                                  agent_id="a1"), "allow")

    def test_subagent_matched_by_transcript(self):
        self.write_marker()
        self.assertEqual(self.pre("Bash", {"command": "git commit -m x"}, session_id="sub",
                                  agent_id="a1", transcript_path="/t/main.jsonl"), "deny")
        self.assertEqual(self.pre("Bash", {"command": "git push"}, session_id="sub",
                                  transcript_path="/t/main.jsonl"), "allow")

    def test_tools(self):
        self.write_marker()
        self.assertEqual(self.pre("AskUserQuestion", {}), "deny")
        self.assertEqual(self.pre("mcp__slack__post", {}), "deny")
        self.assertEqual(self.pre("Skill", {"skill": "ship"}), "deny")
        self.assertEqual(self.pre("Skill", {"skill": "comms:slack-notify"}), "deny")
        self.assertEqual(self.pre("Skill", {"skill": "log-session"}), "allow")
        self.assertEqual(self.pre("Read", {"file_path": "/etc/hosts"}), "allow")

    def test_write_scopes(self):
        self.write_marker()
        in_wt = os.path.join(self.wt, "docs", "a.md")
        in_runs = os.path.join(self.runs, "r1.tasks.md")
        in_main = os.path.join(self.root, "docs", "a.md")
        self.assertEqual(self.pre("Write", {"file_path": in_wt}, agent_id="a1"), "allow")
        self.assertEqual(self.pre("Edit", {"file_path": in_main}, agent_id="a1"), "deny")
        self.assertEqual(self.pre("Write", {"file_path": in_runs}, agent_id="a1"), "deny")
        self.assertEqual(self.pre("Edit", {"file_path": in_runs}), "allow")
        self.assertEqual(self.pre("Write", {"file_path": in_wt}), "deny")
        self.assertEqual(self.pre("Write", {"file_path": in_main}), "deny")
        sneaky = os.path.join(self.wt, "..", "..", "docs", "a.md")
        self.assertEqual(self.pre("Write", {"file_path": sneaky}, agent_id="a1"), "deny")

    def test_stop_blocks_while_ready(self):
        self.write_marker()
        out = self.run_hook(hook_event_name="Stop")
        self.assertEqual(out["decision"], "block")
        self.assertIn("T1", out["reason"])
        self.assertTrue(os.path.exists(os.path.join(self.runs, "ACTIVE")))

    def test_stop_ignored_for_subagent(self):
        self.write_marker()
        self.assertIsNone(self.run_hook(hook_event_name="Stop", agent_id="a1"))

    def test_stop_allows_and_notifies_when_done(self):
        self.write_marker()
        self.write_tasks("done", "done", "blocked", "- run-start\n- T1 done\n- T2 done\n- T3 blocked")
        with mock.patch.object(guard, "notify") as n:
            self.assertIsNone(self.run_hook(hook_event_name="Stop"))
        n.assert_called_once()
        self.assertIn("1 blocked, 2 done", n.call_args[0][2])
        self.assertFalse(os.path.exists(os.path.join(self.runs, "ACTIVE")))

    def test_stop_allows_on_streak(self):
        self.write_marker()
        self.write_tasks("todo", "todo", "todo",
                         "- run-start\n- T4 blocked\n- T5 blocked\n- T6 blocked")
        with mock.patch.object(guard, "notify") as n:
            self.assertIsNone(self.run_hook(hook_event_name="Stop"))
        self.assertIn("early stop", n.call_args[0][2])

    def test_stop_allows_on_halt(self):
        self.write_marker()
        self.write_tasks("blocked", "todo", "todo",
                         "- run-start\n- T1 blocked\n- run-stop halt=wrote outside worktree")
        with mock.patch.object(guard, "notify") as n:
            self.assertIsNone(self.run_hook(hook_event_name="Stop"))
        self.assertIn("halted: wrote outside worktree", n.call_args[0][2])

    def test_old_halt_ignored_after_resume(self):
        self.write_marker()
        self.write_tasks("blocked", "todo", "todo",
                         "- run-start\n- run-stop halt=x\n- run-start")
        self.assertEqual(self.run_hook(hook_event_name="Stop")["decision"], "block")

    def test_stop_gives_up_on_stall(self):
        self.write_marker()
        for _ in range(guard.STALL_LIMIT):
            self.assertEqual(self.run_hook(hook_event_name="Stop")["decision"], "block")
        with mock.patch.object(guard, "notify") as n:
            self.assertIsNone(self.run_hook(hook_event_name="Stop"))
        self.assertIn("stalled", n.call_args[0][2])

    def test_tool_call_resets_stall(self):
        self.write_marker()
        for _ in range(guard.STALL_LIMIT):
            self.run_hook(hook_event_name="Stop")
        self.pre("Read", {"file_path": "x"})
        self.assertEqual(self.run_hook(hook_event_name="Stop")["decision"], "block")

    def test_session_end_keeps_marker(self):
        self.write_marker()
        with mock.patch.object(guard, "notify") as n:
            self.run_hook(hook_event_name="SessionEnd", reason="other")
        self.assertIn("mid-run", n.call_args[0][2])
        self.assertTrue(os.path.exists(os.path.join(self.runs, "ACTIVE")))

    def test_every_decision_logged(self):
        self.write_marker()
        self.pre("AskUserQuestion", {})
        self.pre("Read", {"file_path": "x"})
        with open(os.path.join(self.runs, "r1.guard.log")) as f:
            lines = f.read().splitlines()
        self.assertEqual([l.split()[3] for l in lines], ["deny", "allow"])

    def test_notify_url_from_file(self):
        path = os.path.join(self.root, ".config", "execute-run")
        os.makedirs(path)
        with open(os.path.join(path, "notify-url"), "w") as f:
            f.write("https://ntfy.example/topic\n")
        self.assertEqual(guard.notify_url(), "https://ntfy.example/topic")
        with mock.patch.dict(os.environ, {"RUN_NOTIFY_URL": "https://env.example/t"}):
            self.assertEqual(guard.notify_url(), "https://env.example/t")

    def test_notify_off_without_url(self):
        self.write_marker()
        self.write_tasks("done", "done", "done", "- run-start")
        self.run_hook(hook_event_name="Stop")
        with open(os.path.join(self.runs, "r1.guard.log")) as f:
            self.assertIn("notify off", f.read())


if __name__ == "__main__":
    unittest.main()
