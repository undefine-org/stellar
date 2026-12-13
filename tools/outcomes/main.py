"""Stellar owner CLI, also used by the allowlisted canvas bridge."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from engine import change, current, db, grants, home, plan, read, rows, work
from project import discover, require, head


def summary(row, heads):
    out = {
        k: row.get(k)
        for k in (
            "id",
            "project",
            "goal",
            "workflow",
            "head",
            "tree",
            "time",
            "version",
            "state",
            "question",
            "choices",
            "answer",
        )
    }
    out["total"] = len(row["tasks"])
    out["done"] = sum(t["state"] == "done" for t in row["tasks"].values())
    out["running"] = sum(t["state"] == "running" for t in row["tasks"].values())
    out["issue"] = next((t.get("error") for t in row["tasks"].values() if t.get("error")), None)
    if row["state"] in ("review", "resolved"):
        root = row["root"]
        if root not in heads:
            try:
                heads[root] = head(root)
            except (ValueError, OSError, subprocess.SubprocessError):
                heads[root] = None
        if row["head"] != heads[root] or (row["include"] and not current(row)):
            out["state"] = "stale"
    return out


def start_worker():
    subprocess.Popen(
        [os.environ["LOOM_MUX_BIN"], "outcome", "work"],
        start_new_session=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def main():
    p = argparse.ArgumentParser(prog="stellar outcome")
    sub = p.add_subparsers(dest="cmd", required=True)
    for op in ("project", "list", "work", "today", "tick"):
        sub.add_parser(op)
    create = sub.add_parser("plan")
    create.add_argument("goal")
    create.add_argument("--workflow")
    create.add_argument("--include", action="append", default=[])
    for op in (
        "show",
        "branch",
        "history",
        "start",
        "pause",
        "resume",
        "stop",
        "answer",
        "revoke",
        "reconcile",
        "promote",
        "patch",
        "toggle",
    ):
        cmd = sub.add_parser(op)
        cmd.add_argument("id")
        if op == "show":
            cmd.add_argument("--through", type=int, default=2**63 - 1)
            cmd.add_argument("--at", type=int, default=2**63 - 1)
        if op in ("start", "pause", "resume", "stop", "answer", "revoke", "reconcile", "toggle"):
            cmd.add_argument("version", type=int)
        if op in ("answer", "reconcile", "toggle"):
            cmd.add_argument("value")
    args = p.parse_args()
    op = args.cmd
    if op == "tick":
        from schedule import tick

        tick()
        work(int(os.getenv("STELLAR_CAPACITY", "4")))
        return {}
    if op == "work":
        work(int(os.getenv("STELLAR_CAPACITY", "4")))
        return {}
    if op == "project":
        info = discover(".")
        info["workflows"] = [
            k
            for spec in grants().values()
            if Path(spec["root"]).resolve() == Path(info["root"])
            for k in spec["workflows"]
        ]
        return info
    if op == "plan":
        return plan(".", args.goal, args.workflow, args.include)
    with db() as c:
        if op in ("list", "today"):
            records = rows(c)
        else:
            row = read(c, args.id, getattr(args, "through", 2**63 - 1), getattr(args, "at", 2**63 - 1))
            if op == "history":
                return [
                    dict(seq=k, at=t, reason=r)
                    for k, t, r in c.execute(
                        "SELECT seq,at,reason FROM events WHERE id=? ORDER BY seq DESC", (args.id,)
                    )
                ]
    if op in ("today", "list"):
        root = None if op == "today" else discover(".")["root"]
        heads = {}
        return [summary(r, heads) for r in records if not root or r["root"] == root]
    if op == "show":
        return dict(row, current=current(row))
    if op == "patch":
        require(row["state"] == "review" and current(row), "No verified draft on this revision")
        sys.stdout.write(row["tasks"]["draft"]["receipt"]["patch"])
        return None
    if op == "branch":
        return plan(
            row["root"], row["goal"], row["workflow"], row["include"], row["id"], row.get("selected")
        )
    if op == "promote":
        require(
            row["state"] == "review" and current(row) and not row["include"],
            "Use a current committed review",
        )
        folder = home() / "workflows"
        folder.mkdir(exist_ok=True)
        path = folder / (row["id"] + ".ec.org")
        with path.open("x") as f:
            f.write(
                "* PAUSED "
                + " ".join(row["goal"].split())
                + "\n:PROPERTIES:\n:ID: "
                + row["id"]
                + "\n:WORKFLOW: "
                + row["workflow"]
                + "\n:MINUTES: 1440\n:END:\n"
            )
        return dict(path=str(path))
    result = change(row["id"], args.version, op, getattr(args, "value", None))
    if result["state"] == "queued":
        start_worker()
    return result


if __name__ == "__main__":
    try:
        result = main()
        if result is not None:
            print(json.dumps(dict(ok=True, result=result)))
    except Exception as exc:
        print(json.dumps(dict(ok=False, error=str(exc)[:500])))
        sys.exit(1)
