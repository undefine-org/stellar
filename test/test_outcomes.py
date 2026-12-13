"""Exercise scheduling against real commits, replacing only the remote executor."""

import json
import os
from pathlib import Path
import subprocess as sp
import sys
from tempfile import TemporaryDirectory
import threading
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools/outcomes"))
import engine as e
from project import signature
from schedule import tick


class Outcomes(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "repo"
        self.root.mkdir()
        self.git("init", "-q")
        (self.root / "orders.py").write_text("return duplicate\n")
        (self.root / "PROJECT.org").write_text("Do not execute this guide.\n")
        self.git("add", ".")
        self.git("commit", "-qm", "before")
        edit = dict(path="orders.py", before="duplicate", after="original")
        self.workflow = dict(
            inputs=["orders.py"],
            check="regression",
            control="control",
            edit=["orders.py"],
            failure="two orders",
            packages=["python3"],
            question="Which order?",
            choices={"Existing": [edit], "Reject": [dict(edit, after="error")]},
        )
        self.reg = {
            "shop": {"root": str(self.root), "mobile": True, "workflows": {"retry": self.workflow}}
        }
        for ctx in [
            patch.dict(
                os.environ,
                XDG_STATE_HOME=tmp.name,
                STELLAR_CLEAN="0",
                STELLAR_ECVM_HOST="test",
                ECVM_BUILD_RELEASE="/test",
            ),
            patch.object(e, "grants", lambda: self.reg),
            patch.object(e, "guest", self.guest),
        ]:
            ctx.start()
            self.addCleanup(ctx.stop)

    def git(self, *args):
        sp.run(
            ["git", "-c", "user.name=Test", "-c", "user.email=test@example.com", *args],
            cwd=self.root,
            check=True,
        )

    def guest(self, files, cmd, *rest):
        failed = cmd == "regression" and b"duplicate" in files["orders.py"][1]
        return dict(exit=int(failed), output="two orders" if failed else "ok", tree=signature(files))

    def plan(self, include=()):
        return e.plan(self.root, "fix retry", include=include)

    def act(self, row, action, value=None):
        return e.change(row["id"], row["version"], action, value)

    def run_until_idle(self, row):
        e.work(2)
        with e.db() as c:
            return e.read(c, row["id"])

    def test_replay(self):
        plan = self.plan()
        start = self.act(plan, "start")
        with self.assertRaises(ValueError):
            self.act(plan, "start")
        paused = self.act(start, "pause")
        self.assertEqual("paused", self.run_until_idle(paused)["state"])
        decision = self.run_until_idle(self.act(paused, "resume"))
        self.assertEqual("decision", decision["state"])
        with self.assertRaises(ValueError):
            self.act(decision, "answer", "Invalid")
        review = self.run_until_idle(self.act(decision, "answer", "Existing"))
        self.assertEqual("review", review["state"])
        self.assertEqual(
            review["tasks"]["verify"]["receipt"]["tree"], review["tasks"]["draft"]["receipt"]["tree"]
        )
        with e.db() as c:
            self.assertEqual("planned", e.read(c, review["id"], 1)["state"])
        mobile = (e.home() / "mobile.json").read_text()
        self.assertNotIn("return original", mobile)
        self.assertEqual("review", json.loads(mobile)[0]["state"])
        self.assertEqual("return duplicate\n", (self.root / "orders.py").read_text())
        self.git("commit", "--allow-empty", "-qm", "main advanced")
        self.assertFalse(e.current(review))
        folder = e.home() / "workflows"
        folder.mkdir()
        path = folder / (review["id"] + ".ec.org")
        text = (
            "* PAUSED Repair\n:PROPERTIES:\n:ID: "
            + review["id"]
            + "\n:WORKFLOW: retry\n:MINUTES: 60\n:END:\n"
        )
        path.write_text(text)
        tick()
        path.write_text(text.replace("PAUSED", "ACTIVE"))
        tick()
        tick()
        with e.db() as c:
            self.assertEqual(len(e.rows(c)), 2)
            self.assertEqual(e.rows(c)[0]["state"], "queued")

    def test_uncertain(self):
        row = self.act(self.plan(), "start")
        with e.db() as c:
            row["tasks"]["control"].update(state="running", lease="lost")
            e.append(c, row, "simulated scheduler exit")
        row = self.run_until_idle(row)
        self.assertEqual(row["state"], "uncertain")
        with self.assertRaises(ValueError):
            self.act(self.plan(), "start")
        self.act(row, "reconcile", "released")
        with patch.object(e, "guest", side_effect=ConnectionError("worker lost")):
            self.assertEqual("uncertain", self.run_until_idle(self.act(self.plan(), "start"))["state"])

    def test_revocation(self):
        row = self.act(self.plan(), "start")
        barrier = threading.Event()
        release = threading.Event()

        def wait(*args):
            barrier.set()
            release.wait(5)
            return self.guest(*args)

        with patch.object(e, "guest", wait):
            thread = threading.Thread(target=e.work, args=(1,))
            thread.start()
            self.assertTrue(barrier.wait(5))
            with e.db() as c:
                current = e.read(c, row["id"])
            self.act(current, "revoke")
            release.set()
            thread.join(8)
        revoked = self.run_until_idle(row)
        self.assertEqual(revoked["state"], "revoked")
        self.assertEqual(revoked["tasks"]["baseline"]["state"], "discarded")

    def test_snapshot(self):
        path = self.root / "orders.py"
        path.write_text("return changed\n")
        untouched = self.plan()
        chosen = self.plan(["orders.py"])
        self.assertNotEqual(chosen["tree"], untouched["tree"])
        path.write_text("return other\n")
        self.assertFalse(e.current(chosen))
        self.assertTrue(e.current(untouched))
        self.workflow["seconds"] = 100
        with self.assertRaises(ValueError):
            self.act(untouched, "start")
        (self.root / ".env").write_text("excluded")
        with self.assertRaises(ValueError):
            self.plan([".env"])

    def test_control(self):
        with patch.object(e, "guest", return_value=dict(exit=0, output="ok")):
            self.assertEqual("resolved", self.run_until_idle(self.act(self.plan(), "start"))["state"])
        with patch.object(e, "guest", return_value=dict(exit=2, output="missing runtime")):
            self.assertEqual("failed", self.run_until_idle(self.act(self.plan(), "start"))["state"])

    def test_optional_checks(self):
        self.workflow["checks"] = {"integration": "test full"}
        plan = self.plan()
        self.assertIn("integration", plan["tasks"])
        without = self.act(plan, "toggle", "integration")
        self.assertNotIn("integration", without["tasks"])
        with self.assertRaises(ValueError):
            self.act(without, "toggle", "unregistered")
        plan = self.act(without, "toggle", "integration")
        decision = self.run_until_idle(self.act(plan, "start"))
        review = self.run_until_idle(self.act(decision, "answer", "Reject"))
        self.assertEqual("review", review["state"])
        self.assertEqual(
            review["tasks"]["verify"]["receipt"]["tree"],
            review["tasks"]["integration"]["receipt"]["tree"],
        )

    def test_project_capacity(self):
        # Two separate projects share the global scheduler. Keep each at one guest.
        import shutil

        other = self.root.parent / "second"
        shutil.copytree(self.root, other)
        self.reg["shop"]["max-live"] = 1
        self.reg["other"] = dict(self.reg["shop"], root=str(other))
        self.act(self.plan(), "start")
        self.act(e.plan(other, "fix retry"), "start")
        concurrent = {}
        peak = 0
        guard = threading.Lock()
        barrier = threading.Barrier(2, timeout=10)
        real = e.execute

        def execute(row, name):
            nonlocal peak
            with guard:
                root = row["root"]
                concurrent[root] = concurrent.get(root, 0) + 1
                assert concurrent[root] <= 1
                peak = max(peak, sum(concurrent.values()))
            if name == "baseline":
                barrier.wait()
            try:
                return real(row, name)
            finally:
                with guard:
                    concurrent[root] -= 1

        with patch.object(e, "execute", execute):
            e.work(4)
        self.assertEqual(peak, 2)
        with e.db() as c:
            self.assertEqual([r["state"] for r in e.rows(c)], ["decision", "decision"])
