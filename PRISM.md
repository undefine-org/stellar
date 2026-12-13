# Prism in a working checkout

You have three test windows and an agent waiting on a decision. Which one
needs you? Prism opens the evidence and takes you to the same live terminal.
It works locally without an account.

## Try it on Linux

Build main with Nix flakes. From a trusted Git checkout with a commit, run

```sh
nix run github:undefine-org/stellar/main#stellar -- --clean canvas
```

Use **Today → Run checks**. Read the three commands and open the checks.
**Changes** shows the branch and files, including untracked files. **Diff
size** and **Whitespace** compare tracked changes against HEAD. Ask
`what failed?` or choose **Inspect session**. If everything passed, select
**Diff size**. Choose **Pin snapshot**, open **Changes**, then **Compare**.
The pin is a frozen copy in this page. Refresh output for fresh evidence.

To follow a real build, use the same profile from another terminal. With
the main build of `stellar` on PATH, for example, in a Rust checkout run

```sh
stellar --clean prism check Tests -- cargo test --workspace
stellar --clean prism check Lint -- cargo clippy --workspace -- -D warnings
stellar --clean attach
```

Checks run in separate terminal sessions as your user on the host. Use
trusted projects and commands. The text after `--` is an argument vector.
Use an explicit shell for pipelines. Checks leave a shell open for debugging.
Choose **Focus in terminal** in Prism to stage that session. For untrusted
agent work use [ECVM jobs](JOBS.md). Canvas has no general command entry,
evaluation, publication or grant endpoint.

Ctrl+C in the canvas launcher closes the private link. Sessions keep running.
Use `stellar --clean shutdown` when finished with the clean workspace.
For everyday use omit `--clean` everywhere. This enables your init, jobs
and optional saves. The v0.1.0 daemon predates Prism. Use the separate clean
profile to try main while keeping an older workspace running.

## Five ways to work

| You want to | Start here | What happens next |
| --- | --- | --- |
| Catch up | **Today** | A pending decision comes first. Otherwise inspect a failed session or a report. |
| Get a fix drafted | **Today → New outcome** | Describe the change, preview the plan and start the checks. Open the draft to inspect the patch. [Setup and scope](OUTCOMES.md) |
| Resume a task | **Sessions** or **Tasks** | Search by project or filter by **Needs attention**. Open a session and choose **Focus in terminal** to stage it in the attached terminal. |
| Check your edits | **Today → Run checks** | Review the three commands. Compare their output with **Pin snapshot** and **Compare with**. |
| Arrange your workspace | **Canvas** or **Prism** | Move panels in Canvas. Preview a display change in Prism, try it live and optionally keep it. |

The sidebar shows the same terminal sessions as the Loomux workbench. Use
**☰** or **B** to toggle it. Expand a project, search or press Enter on a
match. **+ Shell** starts a session in the current checkout. Rename a
session or choose **End session** and confirm to close its terminals.
Closing the dialog alone leaves them running. The Work tab and job-owned
sessions are protected. Restart with an updated daemon before using the
new management controls.

On a phone, use the bottom tabs. **☰** opens the session list. Canvas
stacks panels for scrolling and preserves your desktop layout.

## Find the decision

- **Ctrl+K** or **⌘K** searches outcomes, session names, projects, jobs and the last
  30 runs. Enter opens the first match. Try `find failed` in Prism.
- **Catch me up** opens a waiting, stuck or failed session, then falls back
  to a run needing review. Exit badges use OSC 133 command markers. Ordinary
  shells without integration may have no status. A historical failure in an
  open session can still be visible after another session fixes the cause.
- Select a scheduled job to inspect concurrency, permissions and recent runs.
  Select a report for its text and events. Compare it with a terminal snapshot.
- Drag panel titles or focus them and use arrow keys. Resize from the corner.
  Drag the background to pan, scroll over it to zoom, press F to fit and /
  to ask. **Arrange** resets positions. **Save layout** writes panel bounds
  separately from preferences.

## Try a change

Ask `light theme and rail 32` or use the controls. Check the difference and
the Enchant form. **Try live** updates the running environment. **Undo**
returns to the previous display. **Keep on startup** writes only display
preferences. Undoing a live change leaves saved choices alone.

Open **Time travel** from a history entry. The revision limits what Stellar
knew. The timestamp selects when the settings were in effect. Inspect any
pair, then preview the result and apply it as a new revision. The latest
32 entries are listed. The full display history lives in this daemon.
A restart or handoff begins a fresh display history. Job reports have
separate durable storage.

In the terminal press Ctrl+g then h for local display requests. Type
`apply`, `discard`, `show`, `undo` or `save`. For scripting, inspect JSON
before passing the returned ticket to the next operation.

```sh
stellar prism ask 'focus mode'
stellar prism apply 'TICKET_FROM_PREVIEW'
stellar prism board
stellar prism at 2
stellar prism doc stellar.core/tune!
```

## Model assistance is optional

For an OpenAI-compatible local HTTP gateway set `STELLAR_MODEL_URL` in
the canvas launcher environment. Optional settings are `STELLAR_MODEL_KEY`
and `LOOMUX_HARNESS_MODEL`. Use a trusted local gateway. The client uses
plain HTTP. Clean mode removes model URLs.

**Ask Prism** uses local rules. **Ask model** opens an editable draft.
Check the text, especially when starting from output, a report or a comparison.
Remove secrets before sending. Advice sends that draft. Display proposals
also send the four current values. Follow-up opens another editable draft.
CLI equivalents are `stellar prism advise '…'` and `stellar prism model '…'`.
Canvas displays replies as text or validates display data. The terminal’s
legacy explicit `chat ` command has separate context and execution settings.
Configured background title and triage services also have their own policy.

The loopback URL printed by `stellar canvas --no-open` grants access to
private terminal output. Keep it out of logs and screenshots. The page
removes the fragment and keeps the capability in tab session storage for
reloads. Stop the launcher to invalidate it.

Read the [executable study](research/2612-prism.ec.org) and
[engineering field journal](research/2612-prism-field-journal.ec.org).
