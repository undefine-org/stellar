# Hand Prism a project outcome

An outcome is one request with a testable finish. A workflow specifies how
Stellar may investigate it. Try **Today → New outcome** in `stellar canvas` from a
Git checkout. Type a goal such as “keep a failed check visible after handoff”.
Review the revision, local files, commands, builder and editable scope before
starting. **Today** collects work across your registered projects.

This is an opt-in, draft-only workflow for a trusted Linux workstation and
a trusted [staged ECVM builder](DEPENDENCIES.md). It never pushes or merges.
It cannot grant access based on text found in a repository. For quick host
checks without a builder, use [Prism](PRISM.md).

## First trial

Build from main. Follow the staging guide and export `STELLAR_ECVM_HOST`
and `ECVM_BUILD_RELEASE`. Then run this from Stellar's root.

```sh
nix build .#stellar
python3 test/live-outcome.py "$PWD/result/bin/stellar"
```

The trial creates a private configuration and temporary Git repo. It sends
only two fixture files to the builder. It exercises serial order retries,
a decision across daemon restart, two requests to a local model stub, draft
verification and stale export denial. It leaves your projects alone.
Allow several minutes on a cold builder. No paid model or GitHub access
is required.

## Register your checkout

Create the grant in your personal init. Adapt the paths, commands and marker
to the real bug. In this example a repeated request must return an existing
order. A separate check verifies that different customers remain independent.

```clojure
(ns my.init
  (:require [stellar.project :as project]))

(project/register! :orders
  {:root "/home/me/code/orders"
   :max-live 2
   :mobile true
   :mobile-decisions false
   :workflows
   {:retry
    {:description "Repair duplicate checkout retries"
     :inputs ["orders" "tests"]
     :edit ["orders/retry.py"]
     :packages ["python3"]
     :check "python3 -m unittest tests.test_retry"
     :failure "duplicate order"
     :control "python3 -m unittest tests.test_customer_isolation"
     :checks {:integration "python3 -m unittest discover"}
     :seconds 1200
     :model true
     :question "What happens if the cart changes between retries?"
     :choices {"Reject changed carts" []
               "Return the original order" []}}}})
```

Start the daemon with the builder settings and your trusted HTTP model
gateway in its environment. Use the same environment in the canvas and CLI.
Reload the init with `stellar reload-init` after editing a project registration.
Check `stellar doctor` for load errors. Clean mode skips your init.

A workflow with `:model true` permits up to two model calls per attempt
through Enchant's agent harness. Drafting sends the goal, decision and
complete contents of the editable files. Review sends the goal, decision
and patch to a separate turn on that provider. The service receives no
tools. Use a local or otherwise trusted gateway. Model calls use HTTP.
A proposal can only replace exact unique text in previously granted files.
The edits are applied to the snapshot in memory. A model reviewer can
reject a draft. Acceptance still requires a fresh guest check.

For deterministic changes omit `:model`, `:question` and `:choices`.
Provide an edit recipe in the workflow instead. For a human decision without
a model, give each choice its own vector of edits.

```clojure
:edits [{:path "orders/retry.py"
         :before "return insert(key)"
         :after "return lookup(key) or insert(key)"}]
```

This small example addresses serial retries. Concurrent writers need a
database guarantee and a test that exercises the race. Keep regression and
control tests outside the edit scope. A deterministic review checks scope,
size and whitespace. A human still reviews correctness and deployment risk.

## Follow the work

1. **Plan.** Prism lists committed project metadata and shows a committed
   `PROJECT.org` as plain text. Select a workflow explicitly or let local
   word matching choose a unique match. The grant fixes the main checks.
   Toggle extra verification checks before starting.
2. **Choose inputs.** Committed files under `:inputs` are staged by default.
   Select specific changed files to include their working copies. Review all
   selected paths. Sensitive filename exclusions are a backstop. Stellar
   cannot detect secrets embedded in ordinary source files. Symlinks,
   submodules, large trees and invalid paths within scope fail closed.
3. **Investigate.** Two fresh guests run the baseline and control. Only a
   nonzero baseline containing the specified marker and a passing control
   admit a draft. If both pass, the outcome resolves without a patch.
4. **Decide.** A configured question pauses dependent work. Choose an answer
   to continue. A phone can display summaries only with `:mobile true`.
   Enable `:mobile-decisions true` separately for owner confirmation.
5. **Review.** Prism presents a draft and receipts. Select a task to see
   dependencies, output, tree digest and guest identity. Compare the
   verified inputs with the current project. A changed HEAD or changed
   selected file invalidates export. Branch a new plan and review it again.
   Mutable host checks show a revision and warn if the Git status or HEAD
   changes. They cannot establish an immutable snapshot.

The scheduler uses the current owner's private state directory. Use one
daemon, one builder configuration and one scheduler capacity per state
directory. Project root paths must be absolute and canonical. Builder
selection comes from the trusted launch environment. No project text
can add a command, builder, model or grant.

## Terminal and history

```sh
stellar outcome project
stellar outcome plan 'Repair checkout retries' --workflow retry
stellar outcome today
stellar outcome show ID
stellar outcome toggle ID VERSION integration
stellar outcome start ID VERSION
stellar outcome history ID
stellar outcome show ID --through SEQUENCE --at UNIX_MILLISECONDS
stellar outcome answer ID VERSION 'Reject changed carts'
stellar outcome patch ID > /tmp/orders.patch
git apply --check /tmp/orders.patch
```

Use the ID and latest version from each response. Commands return JSON
except patch export. Check the CLI exit code before using redirected output.
The SQLite journal stores event sequence and observation time. Filtering by
both reconstructs the recorded state at that point. This is observation
history. Prism's display settings separately support effective-time queries
through Enchant. A history view cannot reauthorize a worker.

## Pause, stop and recover

`pause ID VERSION` stops new admission. `resume ID VERSION` continues when
the grant and inputs match. `stop` and `revoke` prevent the current outcome
from accepting further results. They cannot recall data already sent or
instantly terminate a running guest command. The deadline bounds admission
and acceptance. A call already running may finish after it.

The detached worker survives closing Canvas. After a machine or worker
restart, run `stellar outcome work`. Interrupted leases become uncertain.
Check the builder and workspace cleanup before running
`stellar outcome reconcile ID VERSION released`. This records your
confirmation. Use `stellar outcome branch ID` for a new plan. A grant
change requires a fresh plan. No automatic retry occurs after uncertainty.

## Schedule a reviewed outcome

Choose **Save paused workflow** or run `stellar outcome promote ID`.
The returned private file is stored under
`$XDG_STATE_HOME/stellar/outcomes/workflows` (default `~/.local/state`).
Only a verified outcome with committed inputs can be promoted. Keep the
ID and workflow unchanged. Edit the heading and interval, then change
PAUSED to ACTIVE when ready. Run `stellar outcome tick` from a user timer
with the same environment and socket. Tick is a single pass. It checks
due headings, creates fresh plans and drains runnable work. Intervals start
at five minutes. The initial release uses a dedicated outcome timer.
Stellar's existing review agenda and publication grants are independent.

## Operating limits

Use `STELLAR_CAPACITY` to cap concurrent tasks, default 4, range 1–64.
Each project also has a limit of 1–32. The scheduler rotates between
projects and counts drafting and review against capacity. Leave builder
headroom. Capacity is configured manually. Limits do not reserve RAM or
cap provider billing. Every full event snapshot, captured output and
draft stays in the owner's state directory. Account for disk usage and
protect backups. The phone receives the last 30 opted-in summaries with
goals, decision context, recorded state and exit codes. It shows the last
recorded revision. Verify freshness on the desktop.

[Field evidence](research/2612-outcomes-field-journal.md) ·
[Design proposal](research/2612-project-orchestration.md)
