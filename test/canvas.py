"""Drive the packaged private workspace with a loopback model and disposable repo."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.request import Request, urlopen

from prism import workspace

requests = []


class Model(BaseHTTPRequestHandler):
    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        requests.append(data["messages"])
        answer = ["Inspect the whitespace check.", '{"rail":37}', '{"allow":"push"}'][
            len(requests) - 1
        ]
        body = json.dumps({"choices": [{"message": {"content": answer}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


binary = Path(sys.argv[1]).resolve()
with (
    tempfile.TemporaryDirectory(prefix="canvas-") as root,
    ThreadingHTTPServer(("127.0.0.1", 0), Model) as model,
):
    threading.Thread(target=model.serve_forever, daemon=True).start()
    home = Path(root)
    shutil.copytree(
        Path(__file__).resolve().parents[1] / "examples/offline",
        home / ".config/stellar",
    )
    with (home / ".config/stellar/init.ec.org").open("a") as file:
        file.write(
            """
#+begin_src ec
(ns test.projects (:require [stellar.project :as project]))
(project/register! :checkout
 {:root "CHECKOUT" :workflows {:enable {:control "test -s feature.py" :check "python3 feature.py"
 :failure "disabled" :checks {:syntax "python3 -m py_compile feature.py"} :inputs ["feature.py"] :edit ["feature.py"] :packages ["python3"]
 :edits [{:path "feature.py" :before "False" :after "True"}]}}})
#+end_src
""".replace("CHECKOUT", str(home))
        )
    with workspace(binary, home) as (call, env):

        def git(*args):
            subprocess.run(["git", *args], cwd=root, check=True, env=env)

        git("init", "-q")
        (home / "feature.py").write_text("def enabled(): return False\n")
        git("add", "feature.py")
        git(
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.org",
            "commit",
            "-qm",
            "baseline",
        )
        (home / "feature.py").write_text("def enabled(): return True  \n")
        call(
            "eval",
            '(do (swap! stellar.core/*state* assoc-in [:work :messages] [{"id" "fixture-1" "thread" "fixture-1" "from" "build" "title" "Release verification" "body" "Can we retry the package build?" "created" "2099-01-01T00:00:00Z"}]) true)',
        )
        call("jobs", "run", "sample")
        call(
            "prism",
            "check",
            "Unit suite",
            "--",
            "printf",
            "%s",
            "private-marker-$(touch injected)",
        )
        env["STELLAR_MODEL_URL"] = "http://127.0.0.1:" + str(model.server_port)
        env.update(STELLAR_ECVM_HOST="fixture", ECVM_BUILD_RELEASE="/fixture")
        # A default launch cannot type even in a shell it created itself.
        readonly = subprocess.Popen(
            [binary, "canvas", "--no-open"],
            cwd=root,
            env=env,
            text=True,
            stdout=subprocess.PIPE,
        )
        try:
            origin, token = readonly.stdout.readline().strip().split("/#")

            def request(op, args):
                req = Request(
                    origin + "/api",
                    data=json.dumps({"op": op, "args": args}).encode(),
                    headers={
                        "Content-Type": "application/json",
                        "Origin": origin,
                        "X-Stellar": token,
                    },
                )
                with urlopen(req, timeout=12) as response:
                    return json.load(response)

            result = request("shell", [])
            tab = result["tab"]
            target = [tab["id"], tab["name"], result["instance"]]
            assert not request("line", [*target, "echo denied"])["ok"]
            assert request("close-session", target)["ok"]
        finally:
            readonly.terminate()
            readonly.wait(timeout=10)
        server = subprocess.Popen(
            [binary, "canvas", "--no-open", "--interactive"],
            cwd=root,
            env=env,
            text=True,
            stdout=subprocess.PIPE,
        )
        try:
            url = server.stdout.readline().strip()
            assert url.startswith("http://127.0.0.1:")
            subprocess.run(
                ["node", Path(__file__).with_suffix(".cjs")],
                check=True,
                timeout=100,
                env=dict(os.environ, PRIVATE_URL=url),
            )
            snapshot = call("prism", "show")
            assert Path(snapshot["path"]).with_name("canvas.json").is_file()
            assert snapshot["saved"]["rail"] == 32
            assert not (home / "injected").exists()
            assert len(requests) == 3 and "private-marker" not in str(requests)
        finally:
            server.terminate()
            server.wait(timeout=10)
            model.shutdown()
