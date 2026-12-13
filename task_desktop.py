"""A persistent ecwm workspace, with optional per-session Wayland outputs."""

import argparse
import base64
import curses
import fcntl
import hashlib
import json
import os
import re
import select
import shlex
import socket
import subprocess as sp
import sys
import tempfile
import termios
import time
import tty
from pathlib import Path

ENV = os.environ
PROFILE = ENV.get("STELLAR_PROFILE", "loom-mux")
RT = Path(ENV.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
FOOT = ENV.get("LOOMUX_DESKTOP_TERMINAL", "foot")
SELF = [sys.executable, __file__]
ERRORS = (OSError, ValueError, RuntimeError, sp.SubprocessError)


def exchange(path, text):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(25)
        s.connect(str(path))
        s.sendall((text + "\n").encode())
        with s.makefile("rb") as stream:
            line = stream.readline()
            if not line:
                raise RuntimeError(f"No reply from {path}")
            return line.decode().strip()


def rpc(op, **args):
    return json.loads(
        exchange(
            ENV["LOOM_MUX_SOCKET"], json.dumps(dict(op=op, **args), ensure_ascii=False)
        )
    )


def clean(text):
    return "".join(c if c.isprintable() else " " for c in text)


def sessions():
    result = []
    for tab in rpc("tabs")["tabs"]:
        if tab["kind"] != "work" and tab["panes"]:
            result.append(Task(tab))
    # Keep GUI apps reachable even after the last shell in a tab exits.
    # Never reuse its pane ID, which can now refer to a different shell.
    live = {t.unit for t in result}
    for path in RT.glob("loom-task-*.json"):
        if path.stem in live:
            continue
        try:
            meta = json.loads(path.read_text())
            if meta["socket"] != ENV["LOOM_MUX_SOCKET"]:
                continue
            task = Task(meta)
            if task.unit == path.stem and task.state():
                result.append(task)
        except (*ERRORS, KeyError, TypeError):
            continue
    return result


def resolve(tasks, ref):
    for matches in (
        [t for t in tasks if ref in t.ids],
        [t for t in tasks if ref == t.name],
    ):
        if len(matches) == 1:
            return matches[0]
        if matches:
            raise ValueError("Ambiguous name. Choose a pane ID from desktop list")
    raise ValueError(f"No such session {ref!r}. See desktop list")


class Task:
    def __init__(self, tab):
        self.tab = tab
        self.panes = tab["panes"]
        self.ids = [tab["id"], *(p["id"] for p in self.panes)]
        p = self.panes[0] if self.panes else tab
        if not self.panes:
            self.ids.append(tab["id"])
        self.name = clean(tab["name"] or p["id"])
        self.cwd = p["cwd"] or str(Path.home())
        # A daemon can recycle IDs after a restart. Include the PTY process
        # in the key, but never the mutable tab title or focused split.
        key = [
            ENV["LOOM_MUX_SOCKET"],
            ENV.get("LOOMUX_DESKTOP_NAME"),
            tab["id"],
            p["id"],
            p.get("pid"),
        ]
        self.uid = (
            p.get("task_id")
            or hashlib.sha256(json.dumps(key).encode()).hexdigest()[:16]
        )
        if not re.fullmatch("[a-z0-9]{1,45}", self.uid):
            raise ValueError("Invalid task ID")
        self.unit = "loom-task-" + self.uid
        self.display = "wayland-" + self.unit
        self.sock = RT / (self.unit + ".sock")
        self.metadata = RT / (self.unit + ".json")

    def project_info(self):
        try:
            return json.loads((RT / (self.unit + ".project")).read_text())
        except (OSError, ValueError):
            return {}

    def state(self):
        try:
            for _ in range(3):
                reply = exchange(self.sock, "(task-windows)")
                if not reply.startswith("{:theme"):
                    return json.loads(reply)
            raise RuntimeError("ecwm did not answer task-windows")
        except (FileNotFoundError, ConnectionRefusedError):
            return {}

    def environment(self):
        env = {
            k: v
            for k, v in ENV.items()
            if k.startswith("ENCHANT_FONT_")
            or k
            in (
                "STELLAR_PROFILE",
                "LOOMUX_DESKTOP_NAME",
                "LOOMUX_DESKTOP_TERMINAL",
                "LOOMUX_ECVM",
                "LOOM_TUI_EC",
                "STELLAR_ECVM_SDK",
                "STELLAR_ECVM_HOST",
                "ECVM_BUILD_RELEASE",
                "LOOMUX_GUEST_VIEW",
                "LOOMUX_BROWSER",
                "FONTCONFIG_FILE",
            )
            or k
            in ("PATH", "SHELL", "LOOM_MUX_BIN", "LOOM_MUX_SOCKET", "LOOM_MUX_SESSION")
        }
        env.update(
            XDG_RUNTIME_DIR=str(RT),
            WAYLAND_DISPLAY=self.display,
            LOOM_TASK_ID=self.unit,
            LOOM_TASK_NAME=self.name,
            LOOM_MUX_PANE=self.ids[1] if self.panes else "",
            LOOM_TASK_TITLE=f"{self.name}  ·  Loom  /  {self.ids[1]}",
            ECWM_SOCKET=str(self.sock),
            ECWM_VNC_PORT="off",
            ECWM_WS_PORT="off",
            ECWM_TERMINAL=FOOT,
            ECWM_LAUNCH=shlex.join(SELF + ["_launch"]),
            MOZ_ENABLE_WAYLAND="1",
            GDK_BACKEND="wayland",
            QT_QPA_PLATFORM="wayland",
            ELECTRON_OZONE_PLATFORM_HINT="wayland",
        )
        return env

    def start(self, argv, compositor=False, workspace=None, scale=1):
        unit = workspace.unit if workspace else self.unit
        group = "loom-delta-" if workspace else "loom-desktop-"
        env = self.environment()
        if workspace:
            env.update(
                WAYLAND_DISPLAY=workspace.display,
                ECWM_SOCKET=str(workspace.sock),
                QT_SCALE_FACTOR=str(font_factor(scale)),
            )

        flags = (
            ["--unit=" + self.unit, "-p", "MemoryMax=2G"]
            if compositor
            else [
                "-p",
                "BindsTo=" + unit + ".service",
                "-p",
                "After=" + unit + ".service",
            ]
        )
        if argv[:3] == [*SELF, "_vm"]:
            flags.extend(["-p", "KillMode=mixed"])
        sp.run(
            [
                "systemd-run",
                "--user",
                "--quiet",
                "--collect",
                "--service-type=exec",
                "--expand-environment=no",
                "--slice=" + group + self.uid + ".slice",
                "--working-directory=" + self.cwd,
                *flags,
                *[f"--setenv={k}={v}" for k, v in env.items()],
                "--",
                *argv,
            ],
            check=True,
        )

    def ensure(self):
        with (RT / (self.unit + ".lock")).open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            state = self.state()
            if state:
                if not state["windows"]:
                    for pane in self.panes:
                        self.start(mirror(pane))
                return
            if not self.panes:
                raise ValueError("Desktop already stopped")
            self.start([ENV["LOOMUX_ECWM"]], compositor=True)
            for _ in range(120):
                if self.state() and (RT / self.display).is_socket():
                    break
                time.sleep(0.05)
            else:
                raise RuntimeError(
                    "ecwm failed to start. Check journalctl --user -u " + self.unit
                )
            meta = {
                "socket": ENV["LOOM_MUX_SOCKET"],
                "id": "gui-" + self.uid,
                "task_id": self.uid,
                "name": self.name,
                "cwd": self.cwd,
                "panes": [],
                "state": "GUI only",
            }
            with tempfile.NamedTemporaryFile(mode="w", dir=RT, delete=False) as f:
                json.dump(meta, f)
            os.replace(f.name, self.metadata)
            for pane in self.panes:
                self.start(mirror(pane))

    def attach(self, host):
        if host == RT / self.display:
            raise ValueError("Cannot attach a compositor to itself")
        self.ensure()
        if self.state().get("path") != str(host):
            reply = exchange(self.sock, f"(attach-host {json.dumps(str(host))})")
            if not reply.startswith("attached "):
                raise RuntimeError(reply)


def font_factor(scale):
    # Wayland clients already apply ecwm's integer wl_output scale.
    return scale / max(1, int(scale + 0.5))


def project_files(task):
    """A bounded, on-demand file list. Keep paths relative to the active pane."""
    try:
        output = sp.check_output(
            ["git", "ls-files", "-z", "--", "."],
            cwd=task.cwd,
            stderr=sp.DEVNULL,
            timeout=2,
        )
    except (OSError, sp.SubprocessError):
        return []
    files = []
    for raw in output.split(b"\0"):
        try:
            name = raw.decode()
        except UnicodeError:
            continue
        if name and name.isprintable() and len(name) <= 300:
            files.append(name)
        if len(files) >= 5000:
            break
    return files


def session_row(task):
    state = task.tab.get("state", "idle")
    agent = next(
        (
            p.get("harness")
            for p in task.panes
            if p.get("state") == state
            and p.get("harness") in ("claude", "codex", "agy", "gemini", "opencode")
        ),
        None,
    )
    folder = task.tab.get("project") or Path(task.cwd).name
    detail = {
        "blocked": "Needs input",
        "stuck": "Stuck",
        "working": "Working",
        "done": "Done",
    }.get(state)
    summary = f"{agent or task.ids[1]}   ·   {detail or folder}"
    if task.tab.get("unread"):
        summary = "●  " + summary
    return {
        "id": task.uid,
        "name": task.name,
        "sub": summary,
        "state": state,
        "layout": task.project_info().get("layout"),
    }


class Workspace(Task):
    """One persistent compositor per daemon. Only the viewer depends on Waypipe."""

    def __init__(self):
        self.uid = hashlib.sha256(ENV["LOOM_MUX_SOCKET"].encode()).hexdigest()[:16]
        self.unit = "loom-workspace-delta-" + self.uid
        self.display = "wayland-" + self.unit
        self.sock = RT / (self.unit + ".sock")
        self.model = RT / (self.unit + ".json")
        self.metrics = RT / (self.unit + ".font")
        self.config = (
            Path(ENV.get("XDG_CONFIG_HOME", Path.home() / ".config"))
            / PROFILE
            / "wm.ec"
        )
        self.cwd = str(Path.home())
        self.name = "Loom"
        self.ids = ["", ""]
        self.panes = []

    def environment(self):
        env = super().environment()
        env.update(
            ECWM_MODEL=str(self.model),
            ECWM_CONFIG=str(self.config),
            LOOM_TASK_TITLE="Loom",
        )
        env.pop("ECWM_LAUNCH")
        return env

    def ensure(self):
        with (RT / (self.unit + ".lock")).open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if not self.state():
                self.start([ENV["LOOMUX_ECWM"]], compositor=True)
                for _ in range(120):
                    if self.state():
                        break
                    time.sleep(0.05)
                else:
                    raise RuntimeError("Check journalctl --user -u " + self.unit)
            if exchange(self.sock, "(reload)") != "ok":
                print(
                    f"Invalid {self.config}. Keeping the last valid settings.",
                    file=sys.stderr,
                )

    def reload(self):
        reply = exchange(self.sock, "(reload)")
        if reply != "ok":
            raise ValueError(f"{self.config} — {reply}")

    def open_project(self, name, tasks):
        projects = json.loads(exchange(self.sock, "(projects)"))
        matches = [p for p in projects if p["name"] == name]
        if len(matches) != 1:
            raise ValueError("Choose a unique project name in wm.ec")
        project = matches[0]
        cwd = Path(project["directory"]).expanduser().resolve(strict=True)
        if not cwd.is_dir():
            raise ValueError("Expected a project directory")
        # Only an explicit launcher action can start a trusted project.
        # Never read or run commands out of a discovered checkout.
        key = hashlib.sha256(
            json.dumps([self.uid, name, str(cwd)]).encode()
        ).hexdigest()[:24]
        link = RT / ("loom-project-" + key)
        if link.exists() and link.read_text() in tasks:
            uid = link.read_text()
            if any(win["owner"] == uid for win in self.state()["windows"]):
                return uid, []
        else:
            argv = project.get("command", [])
            options = {"cmd": argv[0], "args": argv[1:]} if argv else {}
            reply = rpc("new-tab", name=name, cwd=str(cwd), focus=False, **options)
            if not reply.get("ok"):
                raise ValueError(reply.get("error", "Cannot create session"))
            uid = resolve(sessions(), reply["tab"]["id"]).uid
            (RT / ("loom-task-" + uid + ".project")).write_text(
                json.dumps({"profile": key, "layout": project.get("layout")})
            )
            link.write_text(uid)
        # Delay until ecwm has accepted the new owner, including hidden clients.
        return uid, project.get("apps", [])

    def column(self, task, argv, info):
        scale = info["scale"]
        if argv[0] == "@vm":
            if len(argv) < 2:
                raise ValueError("Choose a VM configuration")
            argv = [*SELF, "_vm", str(Path(task.cwd, argv[1]).resolve()), *argv[2:]]
        elif argv[0] in ("@web", "chromium"):
            # Chromium reuses the process owning its profile. A workspace
            # profile must never hand the window to a separate desktop.
            data = Path(ENV.get("XDG_DATA_HOME", Path.home() / ".local/share"))
            profile = (
                data
                / PROFILE
                / "profiles"
                / self.uid
                / task.project_info().get("profile", task.uid)
            )
            profile.mkdir(mode=0o700, parents=True, exist_ok=True)
            restore = len(argv) == 1 and (profile / "Default").exists()
            argv = browser(
                "--force-dark-mode",
                *(["--restore-last-session"] if restore else []),
                *argv[1:],
                profile=profile,
            )
        elif argv[0] in ("foot", FOOT):
            argv = [
                FOOT,
                "-f",
                f"DejaVu Sans Mono:size={info['font'] * font_factor(scale):.1f}",
                "-o",
                "colors-dark.background=101922",
                "-o",
                "csd.preferred=none",
                *argv[1:],
            ]
        task.start(argv, workspace=self, scale=scale)

    def open_pane(self, task, p):
        task.start(
            [*SELF, "_mirror", str(self.metrics), p["id"], str(p["pid"])],
            workspace=self,
        )

    def view(self, host):
        self.attach(host)
        # The bridge owns discovery and exec. ecwm owns rendering, focus,
        # input, layout and application membership, even between viewers.
        previous = None
        metrics = None
        selected = None
        notice = ""
        launched = set()
        pending = []
        file_context = None
        files = []
        refresh = 0
        while host.is_socket():
            if time.monotonic() >= refresh:
                tasks = {t.uid: t for t in sessions() if t.panes}
                refresh = time.monotonic() + 1
                rows = [session_row(t) for t in tasks.values()]
            model = {
                "rows": rows,
                "select": selected,
                "notice": notice or None,
                "files": files,
                "source": file_context,
            }
            changed = model != previous
            if changed:
                with tempfile.NamedTemporaryFile(mode="w", dir=RT, delete=False) as f:
                    json.dump(model, f, ensure_ascii=False)
                os.replace(f.name, self.model)
                previous = model
            try:
                info = json.loads(
                    exchange(self.sock, "(desk true)" if changed else "(desk false)")
                )
            except (FileNotFoundError, ConnectionRefusedError, ConnectionResetError):
                # The user stopped the entire workspace.
                return
            selected = None
            if info["path"] != str(host):
                break
            if info["ready"]:
                size = f"{info['font'] * font_factor(info['scale']):.1f}"
                if metrics != size:
                    with tempfile.NamedTemporaryFile(
                        mode="w", dir=RT, delete=False
                    ) as f:
                        f.write(size)
                    os.replace(f.name, self.metrics)
                    metrics = size
                uid = info["current"]
                context = uid if info.get("files") and uid in tasks else None
                if context != file_context:
                    file_context = context
                    files = project_files(tasks[context]) if context else []
                requests = info["requests"] + pending
                pending = []
                if uid in tasks and uid not in launched:
                    launched.add(uid)
                    if not any(win["owner"] == uid for win in info["windows"]):
                        requests.insert(0, [uid, "pane"])
                for key, command in requests:
                    try:
                        notice = ""
                        if (
                            isinstance(command, list)
                            and command[:1] == ["@project"]
                            and len(command) == 2
                        ):
                            selected, apps = self.open_project(command[1], tasks)
                            pending = [[selected, app] for app in apps]
                            refresh = 0
                        elif command == "new":
                            cwd = tasks[key].cwd if key in tasks else os.getcwd()
                            reply = rpc("new-tab", cwd=cwd, focus=False)
                            selected = resolve(sessions(), reply["tab"]["id"]).uid
                            refresh = 0
                        elif key in tasks:
                            task = tasks[key]
                            if command == "pane":
                                for p in task.panes:
                                    if not any(
                                        w["owner"] == key
                                        and w["app"] == "loom-" + p["id"]
                                        for w in info["windows"]
                                    ):
                                        self.open_pane(task, p)
                            else:
                                self.column(task, command, info)
                    except ERRORS as exc:
                        notice = str(exc)
                        print(notice, file=sys.stderr, flush=True)
            time.sleep(0.14)


def scaled_mirror(metrics, target, pid):
    # Foot reads its font on startup. Replace only this presentation client
    # on density changes. The daemon owns the PTY and all of its children.
    while True:
        size = metrics.read_text()
        with sp.Popen(mirror({"id": target, "pid": pid}, size)) as child:
            while True:
                try:
                    child.wait(timeout=0.6)
                    return
                except sp.TimeoutExpired:
                    if metrics.read_text() != size:
                        child.terminate()
                        break


def mirror(p, size="11"):

    return [
        FOOT,
        "-f",
        f"DejaVu Sans Mono:size={size}",
        "-o",
        "colors-dark.background=101922",
        "-o",
        "colors-dark.foreground=d2dfed",
        "-o",
        "csd.preferred=none",
        "--app-id=loom-" + p["id"],
        "-T",
        "Session " + p["id"],
        "-o",
        "pad=12x10",
        *SELF,
        "_pane",
        p["id"],
        str(p["pid"]),
    ]


def pane(target, pid):
    """One VT viewport, with no mux chrome or global input shortcuts."""
    old = termios.tcgetattr(0)
    rev = None
    delay = 0
    legacy = False
    try:
        tty.setraw(0)
        os.write(1, b"\033[?1049h\033[?7l")
        while True:
            data = {}
            if select.select([0], [], [], delay)[0]:
                raw = os.read(0, 8192)
                if not raw:
                    break
                data["data"] = base64.b64encode(raw).decode()
            cols, rows = os.get_terminal_size()
            if legacy:
                # Transitional path while a pre-upgrade daemon still owns
                # the PTYs. Read only the target, never take over its TUI.
                if data:
                    task = resolve(sessions(), target)
                    if not any(
                        p["id"] == target and p["pid"] == int(pid) for p in task.panes
                    ):
                        break
                    rpc(
                        "send-keys",
                        target=target,
                        text=raw.decode(errors="replace"),
                        enter=False,
                    )
                reply = rpc("read-pane", target=target, format="ansi")
                if reply.get("pane_id") != target:
                    break
                content = reply["content"]
                if content != rev:
                    sys.stdout.write("\033[0m\033[H\033[2J" + content)
                    sys.stdout.flush()
                    rev = content
                delay = 0.12
                continue
            frame = rpc(
                "desktop-pane",
                target=target,
                pid=int(pid),
                rev=rev,
                rows=rows,
                cols=cols,
                **data,
            )
            if frame.get("error") == "unknown op: desktop-pane":
                legacy = True
                continue
            if not frame["ok"]:
                raise RuntimeError(frame["error"])
            if not frame.get("same"):
                rev = frame["rev"]
                cursor = (
                    f"\033[{frame['row'] + 1};{frame['col'] + 1}H\033[?25h"
                    if frame["visible"]
                    else ""
                )
                mouse = (
                    "\033[?1002h\033[?1006h"
                    if frame["mouse"]
                    else "\033[?1002l\033[?1006l"
                )
                sys.stdout.write(
                    "\033[?2026h\033[?25l\033[0m\033[H\033[2J"
                    + frame["ansi"]
                    + mouse
                    + cursor
                    + "\033[?2026l"
                )
                sys.stdout.flush()
            delay = 0.016 if data or not frame.get("same") else min(0.25, delay * 1.5)
    finally:
        termios.tcsetattr(0, termios.TCSADRAIN, old)
        os.write(1, b"\033[?1049l")


def browser(*args, profile=None):
    path = profile or RT / ENV["LOOM_TASK_ID"]
    return [
        ENV.get("LOOMUX_BROWSER", "chromium"),
        "--ozone-platform=wayland",
        "--disable-gpu",
        "--no-first-run",
        "--no-default-browser-check",
        "--user-data-dir=" + str(path),
        "--new-window",
        *(args or ["about:blank"]),
    ]


def current_task():
    for task in sessions():
        if task.unit == ENV["LOOM_TASK_ID"]:
            return task
    raise ValueError("The original session has ended")


def launch(argv):
    task = current_task()
    if argv[0] == "@apps":
        argv = [FOOT, "-T", "Add to " + task.name, *SELF, "_apps"]
    elif argv[0] in ("@web", "chromium"):
        argv = browser(*argv[1:])
    task.start(argv)


def menu(screen, title, choices, action, prompt):
    curses.set_escdelay(40)
    curses.curs_set(0)
    curses.use_default_colors()
    curses.mousemask(
        curses.BUTTON1_CLICKED
        | curses.BUTTON1_PRESSED
        | curses.BUTTON4_PRESSED
        | curses.BUTTON5_PRESSED
    )
    curses.mouseinterval(0)
    for i, fg, bg in [(1, 80, -1), (2, 245, -1), (3, 231, 24), (4, 216, -1)]:
        curses.init_pair(i, fg, bg)
    query, message, pos = "", "", 0
    while True:
        h, w = screen.getmaxyx()
        screen.erase()

        def line(y, text, color=0, bold=False, h=h, w=w):
            if 0 <= y < h and w > 6:
                screen.addnstr(
                    y,
                    2,
                    clean(text),
                    w - 5,
                    curses.color_pair(color) | (curses.A_BOLD if bold else 0),
                )

        line(1, "L O O M    /    " + title, 1, True)
        line(3, "›  " + (query or prompt), 0 if query else 2)
        rows = [
            (k, v) for k, v in choices if k == "new" or query.casefold() in v.casefold()
        ]
        pos = min(max(0, pos), max(0, len(rows) - 1))
        detail = rows[pos][0] if rows else None
        preview = isinstance(detail, Task) and h >= 17
        size = max(1, h - (14 if preview else 9))
        first = max(0, pos - size + 1)
        for i, (_, label) in enumerate(rows[first : first + size], first):
            line(
                5 + i - first,
                ((" ▸ " if i == pos else "   ") + label).ljust(w),
                3 if i == pos else 0,
            )
        if preview:
            line(h - 8, "─" * (w - 6), 2)
            line(
                h - 7,
                detail.cwd
                if len(detail.cwd) < w - 5
                else "…" + detail.cwd[-max(1, w - 7) :],
                1,
            )
            try:
                state = detail.state()
                titles = [
                    win["title"] or win["app"] or "App"
                    for win in state.get("windows", [])
                ]
                line(h - 6, "  ·  ".join(titles) or "Open in a new window")
            except ERRORS as exc:
                line(h - 6, str(exc), 4)
        line(h - 3, message, 4)
        line(h - 2, "↑ ↓  Select     Enter  Open     Esc  Done", 2)
        key = screen.get_wch()
        if key == curses.KEY_MOUSE:
            _, _, y, _, buttons = curses.getmouse()
            if buttons & curses.BUTTON4_PRESSED:
                key = curses.KEY_UP
            elif buttons & curses.BUTTON5_PRESSED:
                key = curses.KEY_DOWN
            elif 5 <= y < 5 + min(size, len(rows)):
                pos = y - 5 + first
                key = "\n"
        if key == "\x1b":
            return
        if key == curses.KEY_UP:
            pos -= 1
        elif key == curses.KEY_DOWN:
            pos += 1
        elif key in ("\r", "\n", curses.KEY_ENTER):
            try:
                message = action(rows[pos][0] if rows else None, query)
                if message is None:
                    return
            except ERRORS as exc:
                message = str(exc)
        elif key in (curses.KEY_BACKSPACE, "\x7f", "\b"):
            query = query[:-1]
            pos = 0
        elif isinstance(key, str) and key.isprintable():
            query += key
            pos = 0


def pick(file):
    def open_task(task, query):
        if task is None:
            return "No matching session"
        if task == "new":
            reply = rpc("new-tab", name=query or "Shell", cwd=os.getcwd(), focus=False)
            task = resolve(sessions(), reply["tab"]["id"])
        task.attach(RT / ENV["WAYLAND_DISPLAY"])
        with open(file, "a") as f:
            print(task.unit, file=f)
        return "Opened " + task.name + "   ·   Pick another or press Esc"

    choices = [
        (
            t,
            f"{t.ids[1]:6} {t.name[:29]:30} {str(t.tab.get('project') or '')[:16]:17} {t.tab.get('state') or ''}",
        )
        for t in sessions()
    ]
    choices.append(("new", "+  New session   ·   type a name to create"))
    curses.wrapper(
        menu, "Sessions", choices, open_task, "Filter by name, project or pane"
    )


def apps():
    task = current_task()
    choices = [
        ([FOOT], "Terminal"),
        (browser(), "Browser"),
        ([FOOT, "-T", "Editor", "vim", "."], "Editor  ·  vim"),
        ([FOOT, "-T", "Processes", "top"], "Processes  ·  top"),
    ]
    present = {win["app"] for win in task.state().get("windows", [])}
    choices.extend(
        (mirror(p), "Reconnect pane  ·  " + p["id"])
        for p in task.panes
        if "loom-" + p["id"] not in present
    )
    for name in ("ecvm.ec", "ecvm.nix"):
        project = Path(task.cwd) / name
        if project.is_file():
            choices.append(
                (
                    [*SELF, "_vm", str(project)],
                    "Build VM  ·  upload tracked project  ·  " + name,
                )
            )
    config = Path.home() / ".config" / PROFILE / "apps.json"
    if config.exists():
        for name, argv in json.loads(config.read_text()).items():
            if (
                isinstance(argv, list)
                and argv
                and all(isinstance(v, str) for v in argv)
            ):
                choices.append((argv, name))

    def add(argv, query):
        if argv is None:
            argv = (
                browser(query)
                if query.startswith(("https://", "http://"))
                else shlex.split(query)
            )
        if argv:
            if argv[0] == "chromium" and "--ozone-platform=wayland" not in argv:
                argv = browser(*argv[1:])
            task.start(argv)
            return None
        return "Choose an app or type a command"

    curses.wrapper(
        menu, task.name, choices, add, "Filter, enter a URL or type a command"
    )


def desktop(args):
    parser = argparse.ArgumentParser(
        prog="loom-mux desktop",
        description="Open one Loom window with a session sidebar. Use Mod+B to hide or show it.",
    )
    parser.add_argument(
        "--session", default=ENV.get("LOOM_MUX_SESSION", "loom"), help="mux daemon"
    )
    parser.add_argument("--display", default=ENV.get("WAYLAND_DISPLAY"))
    sub = parser.add_subparsers(dest="action")
    for name in ("list", "status", "attach", "stop", "run", "vm", "reload", "picker"):
        p = sub.add_parser(
            name,
            help={
                "reload": f"Reload ~/.config/{PROFILE}/wm.ec",
                "picker": "Open separate windows with the classic picker",
                "list": "Show all sessions and their apps",
                "status": "Show active desktops",
                "attach": "Open one window per target",
                "stop": "End a desktop and its GUI apps",
                "run": "Launch a program in a session",
                "vm": "Stage a project on Build and launch guest apps",
            }[name],
        )
        if name == "attach":
            p.add_argument("--display", default=argparse.SUPPRESS)
            p.add_argument("targets", nargs="*")
        elif name in ("stop", "run", "vm"):
            p.add_argument("target", nargs="?" if name == "stop" else None)
            if name == "run":
                p.add_argument("command", nargs=argparse.REMAINDER)
            if name == "vm":
                p.add_argument("config")
                p.add_argument("apps", nargs="*", metavar="PACKAGE[=EXECUTABLE]")
    if "--session" in args and args.index("--session") == 1:
        args = args[1:3] + args[:1] + args[3:]
    opts = parser.parse_args(args)
    if opts.session != ENV.get("LOOM_MUX_SESSION", "loom"):
        ENV.pop("LOOM_MUX_SOCKET", None)
    ENV["LOOM_MUX_SESSION"] = opts.session
    ENV.setdefault("LOOM_MUX_SOCKET", str(RT / "loom-mux" / (opts.session + ".sock")))
    desk = Workspace()
    if opts.action == "reload":
        return desk.reload()
    if opts.action == "stop" and opts.target is None:
        if desk.state():
            sp.run(["systemctl", "--user", "stop", desk.unit + ".service"], check=True)
        desk.model.unlink(missing_ok=True)
        desk.metrics.unlink(missing_ok=True)
        return
    try:
        tasks = sessions()
    except (FileNotFoundError, ConnectionRefusedError):
        if opts.session != ("stellar" if PROFILE == "stellar" else "loom") or opts.action in ("stop", "status", "list"):
            raise
        sp.run(["systemctl", "--user", "start", PROFILE + ".service"], check=True)
        tasks = sessions()
    shared = desk.state() if opts.action in ("status", "list", "run", "vm") else {}
    if opts.action in ("status", "list"):
        if shared:
            print(
                "Loom",
                shared["width"],
                "×",
                shared["height"],
                str(shared["scale"]) + "×",
                "visible" if shared["attached"] else "parked",
                "· shortcuts active" if shared.get("capturing") else "",
            )
        for task in tasks:
            state = task.state()
            grouped = [
                w for w in shared.get("windows", []) if w.get("owner") == task.uid
            ]
            if grouped:
                state = {
                    "attached": (shared["attached"] and shared["current"] == task.uid)
                    or state.get("attached"),
                    "windows": grouped + state.get("windows", []),
                }
            if opts.action == "status" and not state:
                continue
            label = (
                "visible" if state.get("attached") else "parked" if state else "idle"
            )
            print(f"{task.ids[1]:6} {label:8} {task.name}")
            for win in state.get("windows", []):
                print(
                    "   ",
                    "›" if win["focused"] else " ",
                    win.get("pid", ""),
                    clean(win["app"] or ""),
                    clean(win["title"] or ""),
                )
        return
    if opts.action in ("run", "stop", "vm"):
        task = resolve(tasks, opts.target)
        if opts.action == "stop":
            if task.state():
                sp.run(
                    ["systemctl", "--user", "stop", task.unit + ".service"], check=True
                )
            else:
                if any(w["owner"] == task.uid for w in desk.state().get("windows", [])):
                    sp.run(
                        [
                            "systemctl",
                            "--user",
                            "stop",
                            "loom-delta-" + task.uid + ".slice",
                        ],
                        check=True,
                    )
            task.metadata.unlink(missing_ok=True)
            return
        cmd = (
            opts.command
            if opts.action == "run"
            else [*SELF, "_vm", str(Path(task.cwd, opts.config).resolve()), *opts.apps]
        )
        if not cmd:
            parser.error("Supply a program to run")
        if cmd[0] == "foot":
            cmd[0] = FOOT
        if not shared and cmd[0] in ("chromium", "@web"):
            cmd = browser(*cmd[1:], profile=RT / task.unit)
        if shared:
            desk.column(task, cmd, shared)
        else:
            task.ensure()
            task.start(cmd)
        print("Started in", task.name)
        return
    if not opts.display:
        parser.error("Use waypipe ssh work loom-mux desktop")
    host = RT / opts.display
    if not host.is_socket() or host.name.startswith("wayland-loom"):
        parser.error("Choose a host Wayland display outside Loom")
    if opts.action is None or (opts.action == "attach" and not opts.targets):
        return desk.view(host)
    targets = getattr(opts, "targets", [])
    if targets:
        selected = [resolve(tasks, ref) for ref in targets]
        for task in selected:
            task.attach(host)
    else:
        with tempfile.NamedTemporaryFile(dir=RT) as f:
            sp.run(
                [
                    FOOT,
                    "--app-id=loom-sessions",
                    "-T",
                    "Loom · Sessions",
                    "-W",
                    "76x26",
                    "-o",
                    "colors-dark.background=101922",
                    "-o",
                    "csd.preferred=none",
                    "-f",
                    "DejaVu Sans Mono:size=12",
                    "-o",
                    "pad=14x12",
                    *SELF,
                    "_pick",
                    f.name,
                ],
                env=dict(ENV, WAYLAND_DISPLAY=str(host)),
                check=True,
            )
            opened = f.read().decode().splitlines()
        selected = [task for task in sessions() if task.unit in opened]
    # A later viewer can take an output to another host. Never detach it
    # when this waypipe connection goes away.
    while selected and host.is_socket():
        live = []
        for task in selected:
            try:
                if task.state().get("path") == str(host):
                    live.append(task)
            except ERRORS:
                # A busy compositor must not terminate the waypipe transport
                # for every other window on this connection.
                if task.sock.exists():
                    live.append(task)
        selected = live
        time.sleep(0.6)


if __name__ == "__main__":
    try:
        args = sys.argv[1:]
        match args:
            case ["_mirror", path, target, pid]:
                scaled_mirror(Path(path), target, pid)
            case ["_pane", target, pid]:
                pane(target, pid)
            case ["_pick", file]:
                pick(file)
            case ["_apps"]:
                apps()
            case ["_launch", *cmd]:
                launch(cmd)
            case ["_vm", config, *packages]:
                os.execlp("bash", "bash", ENV["LOOMUX_ECVM"] + "/desktop-run", config, *packages)
            case _:
                desktop(args)
    except ERRORS as exc:
        sys.exit(f"loom-mux desktop: {exc}")
