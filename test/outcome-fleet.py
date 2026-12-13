"""Measure the real journal and scheduler with synthetic receipts and no network."""

import copy
from pathlib import Path
import sys
import time
import tempfile
import os
import threading
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools/outcomes"))
import engine as e

total = int(sys.argv[1] if len(sys.argv) > 1 else 100)
assert 1 <= total <= 500
leases = set()
active = {}
peak = 0
guard = threading.Lock()


def simulate(row, name):
    global peak
    with guard:
        project = row["project"]
        lease = row["tasks"][name]["lease"]
        assert lease not in leases
        leases.add(lease)
        active[project] = active.get(project, 0) + 1
        assert active[project] <= 2
        peak = max(peak, sum(active.values()))
    time.sleep(0.015 if project != 0 else 0.060)
    with guard:
        active[project] -= 1
    return dict(exit=int(name == "baseline"), output="expected regression")


with tempfile.TemporaryDirectory() as tmp:
    os.environ.update(XDG_STATE_HOME=tmp, STELLAR_CLEAN="0")
    with e.db() as c:
        for i in range(total):
            row = dict(
                id=str(i),
                project=i % 8,
                root=str(i % 8),
                limit=2,
                state="queued",
                choices=[],
                deadline=time.time() + 300,
                tasks={
                    k: dict(state="waiting", needs=needs)
                    for k, needs in copy.deepcopy(e.GRAPH).items()
                },
            )
            e.append(c, row, "synthetic load")
    start = time.monotonic()
    with (
        patch.object(e, "execute", simulate),
        patch.object(e, "freeze", return_value=({}, dict(failure="expected"))),
    ):
        e.work(12)
    with e.db() as c:
        results = e.rows(c)
        assert len(results) == total and all(r["state"] == "review" for r in results)
    assert len(leases) == total * len(e.GRAPH) and peak <= 12
    print(
        f"{total} outcomes, {len(leases)} unique leases, peak {peak}, {time.monotonic() - start:.2f}s, "
        f"{(e.home() / 'journal.sqlite').stat().st_size / 1048576:.1f} MiB"
    )
