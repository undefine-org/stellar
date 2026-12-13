"""A promoted heading can only repeat its original scoped workflow."""

import fcntl
import re
import time

from engine import ACTIVE, db, home, plan, read, rows
from project import require


def tick():
    folder = home() / "workflows"
    folder.mkdir(exist_ok=True)
    with (folder / "tick.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for path in folder.glob("*.ec.org"):
            text = path.read_text()
            heading = re.match(
                r"^\* ACTIVE (.+)\n:PROPERTIES:\n:ID: ([0-9a-f]{16})\n:WORKFLOW: ([\w-]+)\n:MINUTES: ([0-9]+)\n:END:\n",
                text,
            )
            if not heading:
                continue
            goal, uid, workflow, minutes = heading.groups()
            require(path.name == uid + ".ec.org" and 5 <= int(minutes) <= 525600, "Invalid recurrence")
            with db() as c:
                old = read(c, uid)
                previous = [r for r in rows(c) if r.get("schedule") == uid]
            require(
                old["state"] == "review" and not old["include"] and workflow == old["workflow"],
                "Promote a fresh reviewed workflow to change scope.",
            )
            if any(
                r["state"] in ACTIVE or time.time() - r["time"] / 1000 < int(minutes) * 60
                for r in previous
            ):
                continue
            candidate = plan(old["root"], goal, workflow, parent=uid, checks=old.get("selected"))
            if candidate["grant"] != old["grant"]:
                raise ValueError("The original grant changed. Review a new plan.")
            from engine import append, change

            with db() as c:
                candidate["schedule"] = uid
                append(c, candidate, "Admitted from recurring Org heading")
            change(candidate["id"], candidate["version"], "start")
