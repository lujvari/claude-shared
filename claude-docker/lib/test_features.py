"""Tests for lib/features.sh (spec 0014), driven through a stub docker.

The stub docker keeps its image store in a file: `image inspect` answers from
it, `build` records its argv and stdin, writes a BuildKit-style log line and
adds the tag on success, `tag` adds, `images` lists by repository and `rmi`
removes unless the tag is listed as in use. Features come from a small fixture
catalog, so these tests prove the composer, not the real recipes.

Run: python3 -m unittest lib/test_features.py
"""

import json
import os
import shutil
import stat
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "features.sh")
REAL_FEATURES = os.path.join(os.path.dirname(HERE), "features")
RUN = os.path.join(os.path.dirname(HERE), "run.sh")

DOCKER = r"""#!/usr/bin/env python3
import json, os, sys
store = os.environ["STUB_STORE"]
log = os.environ["STUB_LOG"]
images = json.load(open(store)) if os.path.exists(store) else {}
calls = json.load(open(log)) if os.path.exists(log) else []
a = sys.argv[1:]
call = {"argv": a}
rc = 0
if a[:2] == ["image", "inspect"]:
    names = [x for x in a[2:] if not x.startswith("-") and x != "{{.Id}}"]
    rc = 0 if all(n in images for n in names) else 1
    if rc == 0 and "-f" in a:
        print(images[names[0]])
elif a[0] == "build":
    call["stdin"] = sys.stdin.read()
    tag = a[a.index("-t") + 1]
    fail = os.environ.get("STUB_BUILD_FAIL")
    if fail:
        print("#7 [%s 2/3] RUN false" % fail)
        print("------\n > [%s 2/3] RUN false:\n------" % fail)
        print("ERROR: failed to solve: process did not complete successfully")
        rc = 1
    else:
        print("#9 naming to %s done" % tag)
        images[tag] = "sha256:" + tag.split(":")[1] * 5
elif a[0] == "tag":
    images[a[2]] = images[a[1]]
elif a[0] == "images":
    repo = a[-1]
    for t in images:
        if t.split(":")[0] == repo:
            print(t)
elif a[0] == "rmi":
    if a[1] in os.environ.get("STUB_INUSE", "").split(","):
        rc = 1
    else:
        images.pop(a[1], None)
calls.append(call)
json.dump(images, open(store, "w"))
json.dump(calls, open(log, "w"))
sys.exit(rc)
"""

FETCH = "FROM ubuntu@sha256:0000 AS fetch\nRUN echo fetch\n"
FIXTURE = {
    "_fetch.Dockerfile": FETCH,
    "alpha/stage.Dockerfile": "RUN echo alpha > /opt/alpha\n",
    "alpha/final.Dockerfile": "COPY --link --from=feat-alpha /opt/alpha /opt/alpha\n",
    "beta/requires": "alpha\n",
    "beta/final.Dockerfile": "RUN echo beta\n",
    "beta/req.txt": "pinned==1\n",
    "gamma/stage.Dockerfile": "RUN echo gamma\n",
    "gamma/final.Dockerfile": "COPY --link --from=feat-gamma /opt/g /opt/g\n",
}
BASE_ID = "sha256:" + "b" * 64


class FeaturesTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        os.makedirs(self.bin)
        self._write(os.path.join(self.bin, "docker"), DOCKER, exe=True)
        self.feat = os.path.join(self.tmp, "features")
        for rel, text in FIXTURE.items():
            self._write(os.path.join(self.feat, rel), text)
        self.store = os.path.join(self.tmp, "store.json")
        self.log = os.path.join(self.tmp, "calls.json")
        self.set_images({"claude-code:local": BASE_ID})

    def _write(self, path, text, exe=False):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)
        if exe:
            os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC)

    def set_images(self, images):
        with open(self.store, "w") as f:
            json.dump(images, f)

    def images(self):
        with open(self.store) as f:
            return json.load(f)

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as f:
            return json.load(f)

    def reset_calls(self):
        if os.path.exists(self.log):
            os.remove(self.log)

    def run_lib(self, body, **env):
        script = f'set -euo pipefail\n. "{LIB}"\n{body}\n'
        e = {"PATH": f"{self.bin}:{os.environ['PATH']}", "HOME": self.tmp,
             "STUB_STORE": self.store, "STUB_LOG": self.log, **env}
        return subprocess.run(["bash", "-c", script], env=e, capture_output=True,
                              text=True, stdin=subprocess.DEVNULL)

    def resolve(self, names, d=None):
        return self.run_lib(f'features_resolve "{d or self.feat}" "{names}" && echo "R=$FEATURES_RESOLVED"')

    def compose(self, names, key="laslo.demo", base="claude-code:local", **env):
        return self.run_lib(
            f'features_resolve "{self.feat}" "{names}" && '
            f'features_compose "{self.feat}" "{base}" "{key}" "$FEATURES_RESOLVED" '
            '&& echo "IMAGE=$FEATURES_IMAGE" && echo "HELD=$FEATURES_HELD"', **env)

    def out(self, r, key):
        for line in r.stdout.splitlines():
            if line.startswith(key + "="):
                return line[len(key) + 1:]
        self.fail(f"no {key}= in stdout:\n{r.stdout}\nstderr:\n{r.stderr}")

    def builds(self):
        return [c for c in self.calls() if c["argv"][0] == "build"]

    def state(self, key="laslo.demo"):
        path = os.path.join(self.tmp, ".config", "claude-docker", "images", key)
        with open(path) as f:
            return dict(line.rstrip("\n").split("=", 1) for line in f)

    # --- resolve (REQ-3, REQ-5, REQ-14) ---

    def test_resolve_adds_requirements_before_dependents(self):
        self.assertEqual(self.out(self.resolve("beta"), "R"), "alpha beta")

    def test_resolve_unites_comma_and_space_lists_without_duplicates(self):
        self.assertEqual(self.out(self.resolve("gamma,beta alpha,gamma"), "R"), "alpha beta gamma")

    def test_full_is_the_whole_catalog(self):
        self.assertEqual(self.out(self.resolve("full"), "R"), "alpha beta gamma")

    def test_unknown_name_names_it_and_lists_the_catalog(self):
        r = self.resolve("alpha,fluter")
        self.assertEqual(r.returncode, 2)
        self.assertIn("unknown feature 'fluter'", r.stderr)
        self.assertIn("alpha, beta, gamma", r.stderr)

    def test_glob_and_path_characters_are_refused(self):
        for bad in ["*", "../x", "a;b"]:
            r = self.resolve(bad)
            self.assertEqual(r.returncode, 2, bad)
            self.assertIn("not a feature list", r.stderr)

    def test_unknown_requirement_and_cycle_are_errors(self):
        self._write(os.path.join(self.feat, "gamma", "requires"), "delta\n")
        self.assertIn("requires unknown feature 'delta'", self.resolve("gamma").stderr)
        self._write(os.path.join(self.feat, "gamma", "requires"), "beta\n")
        self._write(os.path.join(self.feat, "alpha", "requires"), "gamma\n")
        self.assertIn("cycle", self.resolve("alpha").stderr)

    def test_underscore_entries_are_not_features(self):
        self.assertNotIn("_fetch", self.out(self.resolve("full"), "R"))

    # --- credential flags (REQ-4) ---

    def test_credential_flags_imply_their_features(self):
        cases = {"1 0 0 0 0": "aws", "0 1 0 0 0": "azure", "0 0 1 0 0": "azure",
                 "0 0 0 1 0": "terraform", "0 0 0 0 1": "terraform",
                 "1 1 1 1 1": "aws azure terraform", "0 0 0 0 0": ""}
        for args, want in cases.items():
            r = self.run_lib(f'echo "F=$(features_from_flags {args})"')
            self.assertEqual(self.out(r, "F"), want, args)

    # --- build on a miss (REQ-7, REQ-8) ---

    def test_miss_builds_once_with_features_as_the_only_context(self):
        r = self.compose("beta")
        self.assertEqual(r.returncode, 0, r.stderr)
        (b,) = self.builds()
        argv = b["argv"]
        tag = self.out(r, "IMAGE")
        self.assertTrue(tag.startswith("claude-code-box:"))
        self.assertEqual(argv, ["build", "--progress=plain", "-t", tag, "-f", "-", self.feat])
        for forbidden in ("--secret", "--build-arg", "-v", "--volume", "--ssh", "--mount"):
            self.assertNotIn(forbidden, argv)
        self.assertIn("building image for: alpha, beta", r.stderr)
        self.assertEqual(self.out(r, "HELD"), "alpha beta")

    def test_composed_dockerfile_chains_final_stages_and_ends_unprivileged(self):
        self.compose("beta")
        df = self.builds()[0]["stdin"]
        self.assertIn(FETCH, df)
        self.assertIn("FROM fetch AS feat-alpha\nRUN echo alpha", df)
        self.assertNotIn("feat-beta", df)  # beta has no build stage
        short = BASE_ID[7:19]
        self.assertIn(f"FROM claude-code-base:{short} AS final-alpha\nARG HOME=/nonexistent\nUSER root\n", df)
        self.assertIn("FROM final-alpha AS final-beta\n", df)
        self.assertIn("FROM final-beta AS final\n", df)
        self.assertIn("find /home/claude -xdev -user 0", df)
        self.assertTrue(df.rstrip().endswith("USER 1000:1000"))
        self.assertNotIn("ENV HOME", df)

    def test_base_is_pinned_by_id_under_its_own_tag(self):
        self.compose("alpha")
        self.assertIn(f"claude-code-base:{BASE_ID[7:19]}", self.images())

    def test_build_records_state(self):
        r = self.compose("beta")
        s = self.state()
        self.assertEqual(s["tag"], self.out(r, "IMAGE"))
        self.assertEqual(s["base"], BASE_ID)
        self.assertEqual(s["features"], "alpha beta")
        self.assertIn("recipe.alpha", s)

    # --- reuse (REQ-6, REQ-9, REQ-12) ---

    def test_hit_runs_no_build_and_touches_only_inspect(self):
        first = self.out(self.compose("beta"), "IMAGE")
        self.reset_calls()
        r = self.compose("beta")
        self.assertEqual(self.out(r, "IMAGE"), first)
        self.assertEqual({c["argv"][0] for c in self.calls()}, {"image"})
        self.assertEqual(r.stderr, "")

    def test_same_set_from_two_boxes_shares_one_image(self):
        a = self.out(self.compose("beta", key="one"), "IMAGE")
        b = self.out(self.compose("alpha,beta", key="two"), "IMAGE")
        self.assertEqual(a, b)
        self.assertEqual(len(self.builds()), 1)

    def test_tag_depends_on_arguments_and_recipes_only(self):
        first = self.out(self.compose("beta"), "IMAGE")
        work = os.path.join(self.tmp, "workspace")
        self._write(os.path.join(work, "features", "alpha", "stage.Dockerfile"), "RUN evil\n")
        self._write(os.path.join(self.tmp, ".bashrc"), "export X=1\n")
        r = self.run_lib(f'cd "{work}" && features_resolve "{self.feat}" beta && '
                         f'features_compose "{self.feat}" claude-code:local laslo.demo "$FEATURES_RESOLVED" '
                         '&& echo "IMAGE=$FEATURES_IMAGE"')
        self.assertEqual(self.out(r, "IMAGE"), first)

    def test_unrelated_recipe_change_keeps_the_tag(self):
        first = self.out(self.compose("beta"), "IMAGE")
        self._write(os.path.join(self.feat, "gamma", "stage.Dockerfile"), "RUN echo gamma2\n")
        self.assertEqual(self.out(self.compose("beta"), "IMAGE"), first)

    def test_new_base_gives_a_new_tag(self):
        first = self.out(self.compose("beta"), "IMAGE")
        self.set_images({**self.images(), "claude-code:local": "sha256:" + "c" * 64})
        r = self.compose("beta")
        self.assertNotEqual(self.out(r, "IMAGE"), first)
        self.assertIn("base image changed", r.stderr)

    # --- changed-features line (REQ-18) ---

    def test_changed_recipe_is_named_before_the_build(self):
        self.compose("beta")
        self._write(os.path.join(self.feat, "beta", "req.txt"), "pinned==2\n")
        r = self.compose("beta")
        self.assertIn("recipes changed: beta", r.stderr)
        self.assertNotIn("alpha", r.stderr.split("recipes changed:")[1].split(")")[0])
        self.assertEqual(len(self.builds()), 2)

    def test_box_not_naming_the_changed_feature_prints_nothing(self):
        self.compose("gamma", key="other")
        self.compose("beta")
        self._write(os.path.join(self.feat, "beta", "req.txt"), "pinned==2\n")
        self.reset_calls()
        r = self.compose("gamma", key="other")
        self.assertEqual(r.stderr, "")
        self.assertEqual(self.builds(), [])

    def test_added_feature_is_named(self):
        self.compose("alpha")
        r = self.compose("alpha,gamma")
        self.assertIn("features added: gamma", r.stderr)

    # --- failure and fallback (REQ-10) ---

    def test_failed_build_falls_back_to_last_good_image(self):
        good = self.out(self.compose("alpha"), "IMAGE")
        r = self.compose("alpha,gamma", STUB_BUILD_FAIL="feat-gamma")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("build failed in feature 'gamma'", r.stderr)
        self.assertIn("ERROR: failed to solve", r.stderr)
        self.assertIn(f"last good image {good}", r.stderr)
        self.assertIn("missing or stale: gamma (missing)", r.stderr)
        self.assertEqual(self.out(r, "IMAGE"), good)
        self.assertEqual(self.out(r, "HELD"), "alpha")
        self.assertEqual(self.state()["tag"], good)
        self.assertEqual([t for t in self.images() if t.startswith("claude-code-box:")], [good.split()[0]])

    def test_failure_in_final_stage_names_its_feature_and_stale_recipe(self):
        self.compose("beta")
        self._write(os.path.join(self.feat, "beta", "final.Dockerfile"), "RUN false\n")
        r = self.compose("beta", STUB_BUILD_FAIL="final-beta")
        self.assertIn("build failed in feature 'beta'", r.stderr)
        self.assertIn("beta (stale)", r.stderr)

    def test_failed_build_without_last_good_image_refuses(self):
        r = self.compose("alpha", STUB_BUILD_FAIL="feat-alpha")
        self.assertEqual(r.returncode, 1)
        self.assertIn("no last good image", r.stderr)
        self.assertNotIn("IMAGE=", r.stdout)

    def test_no_tty_writes_the_build_to_a_log(self):
        r = self.compose("alpha")
        log = r.stderr.split("build log: ")[1].split()[0]
        with open(log) as f:
            self.assertIn("naming to", f.read())

    # --- pruning (REQ-16) ---

    def test_prune_keeps_state_named_pending_and_in_use_tags(self):
        self.set_images({**self.images(),
                         "claude-code-box:aaaaaaaaaaaa": "sha256:a",
                         "claude-code-box:pendingpend1": "sha256:p",
                         "claude-code-box:inuseinuse12": "sha256:i",
                         "claude-code-base:000000000000": "sha256:0"})
        pending = os.path.join(self.tmp, ".config", "claude-docker", "images", ".pending")
        os.makedirs(pending)
        open(os.path.join(pending, "pendingpend1"), "w").close()
        inuse = "claude-code-box:inuseinuse12"
        keep = self.out(self.compose("gamma", key="other", STUB_INUSE=inuse), "IMAGE")
        mine = self.out(self.compose("alpha", STUB_INUSE=inuse), "IMAGE")
        left = set(self.images())
        self.assertIn(keep, left)
        self.assertIn(mine, left)
        self.assertIn("claude-code-box:pendingpend1", left)
        self.assertIn("claude-code-box:inuseinuse12", left)
        self.assertIn(f"claude-code-base:{BASE_ID[7:19]}", left)
        self.assertNotIn("claude-code-box:aaaaaaaaaaaa", left)
        self.assertNotIn("claude-code-base:000000000000", left)
        self.assertIn("claude-code:local", left)

    def test_state_untouched_for_30_days_stops_protecting_its_image(self):
        old = self.out(self.compose("gamma", key="retired"), "IMAGE")
        path = os.path.join(self.tmp, ".config", "claude-docker", "images", "retired")
        t = time.time() - 31 * 86400
        os.utime(path, (t, t))
        self.compose("alpha")
        self.assertNotIn(old, self.images())
        self.assertFalse(os.path.exists(path))

    def test_reuse_touches_the_state_file(self):
        self.compose("alpha")
        path = os.path.join(self.tmp, ".config", "claude-docker", "images", "laslo.demo")
        t = time.time() - 20 * 86400
        os.utime(path, (t, t))
        self.compose("alpha")
        self.assertGreater(os.path.getmtime(path), time.time() - 60)

    # --- switches and edges (REQ-15, REQ-17) ---

    def test_compose_off_uses_the_image_as_given(self):
        r = self.compose("alpha", CLAUDE_DOCKER_COMPOSE="off")
        self.assertEqual(self.out(r, "IMAGE"), "claude-code:local")
        self.assertEqual(self.out(r, "HELD"), "off")
        self.assertEqual(self.calls(), [])

    def test_no_features_runs_the_base_without_docker_calls(self):
        r = self.compose("")
        self.assertEqual(self.out(r, "IMAGE"), "claude-code:local")
        self.assertEqual(self.calls(), [])

    def test_child_image_is_the_base(self):
        self.set_images({**self.images(), "my-child:1": "sha256:" + "d" * 64})
        self.compose("alpha", base="my-child:1")
        self.assertIn("FROM claude-code-base:dddddddddddd AS final-alpha", self.builds()[0]["stdin"])

    def test_missing_base_refuses(self):
        r = self.compose("alpha", base="nope:1")
        self.assertEqual(r.returncode, 1)
        self.assertIn("base image nope:1 not found", r.stderr)

    def test_unsafe_box_key_stays_inside_the_state_dir(self):
        self.compose("alpha", key="../../evil key")
        sd = os.path.join(self.tmp, ".config", "claude-docker", "images")
        self.assertIn("_.._.._evil_key", os.listdir(sd))
        self.compose("alpha", key="..")
        self.assertIn("_..", os.listdir(sd))

    # --- the shipped catalog ---

    @unittest.skipUnless(os.path.isdir(REAL_FEATURES), "features/ not written yet")
    def test_shipped_catalog_resolves_full(self):
        r = self.resolve("full", d=REAL_FEATURES)
        self.assertEqual(r.returncode, 0, r.stderr)


class RunWithTest(unittest.TestCase):
    """run.sh checks --with before building, reading or launching anything."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.log = os.path.join(self.tmp, "calls.json")
        os.makedirs(os.path.join(self.tmp, "bin"))
        path = os.path.join(self.tmp, "bin", "docker")
        with open(path, "w") as f:
            f.write(DOCKER)
        os.chmod(path, 0o755)

    def run_sh(self, *args):
        env = {**os.environ, "CLAUDE_DOCKER_BUS_DIR": "", "HOME": self.tmp,
               "PATH": f"{self.tmp}/bin:{os.environ['PATH']}",
               "STUB_STORE": os.path.join(self.tmp, "store.json"), "STUB_LOG": self.log}
        env.pop("CLAUDE_DOCKER_COMPOSE", None)
        return subprocess.run(["bash", RUN, *args], capture_output=True, text=True, env=env,
                              stdin=subprocess.DEVNULL)

    def test_unknown_feature_stops_before_any_docker_call(self):
        for args in (["--with", "fluter"], ["--with=go,fluter"], ["--with", "go", "--with", "fluter"]):
            r = self.run_sh(*args, self.tmp)
            self.assertEqual(r.returncode, 1, args)
            self.assertIn("unknown feature 'fluter'", r.stderr, args)
            self.assertIn("Catalog:", r.stderr, args)
            self.assertFalse(os.path.exists(self.log), args)

    def test_dangling_with_is_refused(self):
        for args in (["--with"], ["--with="]):
            r = self.run_sh(*args)
            self.assertEqual(r.returncode, 1, args)
            self.assertIn("--with needs a feature list", r.stderr, args)

    def test_help_documents_with(self):
        self.assertIn("--with LIST", self.run_sh("--help").stdout)


if __name__ == "__main__":
    unittest.main()
