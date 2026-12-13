# One outcome, many workers

13 December 2026 · Design proposal · [Interactive simulation](2612-project-orchestration.html)

A customer presses Pay once. A timeout makes the client try twice. Two
orders arrive. The engineer asks Prism to fix the duplicate and prove the
fix under concurrent retries. They should be able to leave and come back
to either a concrete decision or a reviewable change.

The simulation advances through illustrative events by button. The product
would advance automatically within the agreed scope. No new runtime APIs
or permissions are installed by this proposal.

## What does Prism know about this project?

The header names the repository, worktree, starting revision and included
local changes. Each statement links to its source. There are four kinds
of information, with different lifetimes.

| Source | Example | How it changes |
|---|---|---|
| Observed checkout | Commit, working diff, package roots, lockfiles, CI commands | Rescan on change and before final verification |
| Shared project guide | Which service owns retries, which tests exercise it | Reviewable Org text in Git |
| Personal Enchant configuration | Allowed repository, guest images, spending limits, preferred checks | Trusted init and explicit reload |
| Work history | Earlier attempts, decisions, failing checks and drafts | Append evidence with revision, author and time |

An inference such as “checkout is probably owned by orders” shows its basis
and can be corrected. A previous decision applies within its recorded scope.
A user can promote it to the guide as a proposed edit. A repository hint
cannot authorize an action. Read shared Org as data. Never evaluate a
checkout's init, includes or embedded code on the host.

Default to a committed snapshot. If the checkout is dirty, offer two
specific inputs, committed files only or a reviewed selection of local
changes. Show omitted files and secrets exclusions. Untracked files require
selection. The resulting manifest and content digest travel with every task.
Unrelated worktrees do not share mutable project state.

## The interaction

1. **Ask in context.** From a terminal, report or project, bring a selected
   excerpt into Prism. Show the exact context before sending anything to
   a model. A local plan template works without a model.
2. **Agree on what counts.** Show the observed bug, acceptance checks,
   input revision, allowed edit paths, maximum cost, deadline and external
   effects in one compact brief. The user can edit any requested constraint
   within their grant. Present a safe narrower plan when a request exceeds it.
3. **Work in parallel.** Reproduce the bug and trace the transaction.
   A deterministic test runner needs no model. Give the implementation
   worker both findings. Let an independent reviewer and a fresh verifier
   examine the resulting candidate together.
4. **Ask once where judgment matters.** The client reused a key with a
   different cart. If the project contract already specifies the answer,
   cite it. Otherwise show the two outcomes and which behavior each breaks.
   Let unaffected checks proceed. Record who decided and for which scope.
5. **Return a review packet.** Show the patch, before and after observations,
   exact test inputs, skipped checks, reviewer objections and remaining risks.
   A database constraint can pass tests and still need a migration plan for
   old duplicates. Label the result “Ready for review”. Keep deployment
   readiness separate. Permit inspection, export of a draft patch and reruns.
6. **Resume.** Reopening the project shows what changed since the last visit,
   what is still running, what is blocked and which decision would unblock it.
   Closing a view releases no worker. Pause stops admission. Stop invalidates
   outstanding authority and requests cancellation, showing any work still
   being reconciled.

The default canvas shows the goal, the next decision, evidence and a draft.
An expert can expand dependencies, inspect attempt timelines, pin snapshots
and branch from an earlier plan. The same identifiers back both views.
Across projects, group by decision and impact. “Six builds need the same
missing dependency” is one investigation with six affected runs.

## The smallest new abstraction

Call a finite request an **outcome**. Existing jobs can create outcomes
repeatedly. A person can start one directly. The scheduler owns tasks and
attempts. A session is an optional way to inspect or steer an attempt.

| Record | Stable facts |
|---|---|
| Outcome revision | Goal, project snapshot, acceptance predicates, budget, policy reference, predecessor |
| Task | Dependencies, input artifacts, required capabilities, output type and verifier |
| Attempt | Task revision, lease, worker, effective grant, timestamps and consumption |
| Evidence | Exact input digest, candidate tree, toolchain, command, environment identity, exit status and artifact digest |
| Decision | Question, alternatives, scope, actor, time, answer and superseded decision |

A plan is a versioned acyclic graph. The Enchant harness can propose typed
tasks from a known catalog. Deterministic code validates edges, scope,
estimated cost and required evidence. Reject cycles, unknown operations
and unbounded fan-out. A repair adds a bounded successor instead of
changing a finished task. The default allows one repair with remaining
budget. The verifier owns a frozen regression check outside the candidate
so a patch cannot pass by deleting its test.

Assign one writer per candidate in the first version. Multiple candidate
branches may compete later. Never combine independently passing patches
without verifying the integrated tree. Workers exchange immutable artifacts
through the host. A model's statement that a test passed is a claim.
A separately captured execution receipt identifies what actually ran.

## When the world moves

A result belongs to its exact inputs. On a new project head, preserve the
old packet and immediately remove the current-ready label. Check the new
baseline first. If the problem disappeared, return evidence of that and
retire the draft. Otherwise replay the draft in isolation, surface conflicts
and verify the new candidate. Always rerun final integration on a changed
tree. Reuse narrow intermediate results only when all declared inputs are
unchanged and the input boundary was enforced. Default to the whole tree.

Use Enchant history to ask both “what did we know when I left?” and
“which revision was effective when this ran?” Project a durable event
journal into that history. Prism's current display history is daemon-local
and unsuitable as the durable source. Historical replay cannot resurrect
an expired grant, recall a network action or re-execute a command.

## Authority and recovery

Reuse Stellar's [review policy](../JOBS.md) principles. A worker receives
the intersection of the original grant, current policy and task scope.
A new permission requires a new admission. Keep separate grants for model
disclosure, reads, guest execution, draft export and external effects.
Start with offline ECVM execution and draft artifacts only. No GitHub
writes, customer data, host agent shell or automatic edits to a checkout.
A project incapable of running offline reports the missing prerequisite.

Reserve capacity before launch. Enforce simultaneous guests, time,
command and model budgets across all attempts, including retries. Treat a
worker lost during launch as uncertain. Reconcile its lease before allowing
replacement. A late result may be retained for inspection but cannot
supersede the accepted attempt. Deduplicate by outcome revision, task and
attempt. A daemon restart rebuilds pending decisions from recorded events.

Separate ready tasks from running guests. Use fair per-project queues,
reserve interactive capacity, and stop admitting work under memory pressure.
The [existing trial](2612-fleet-trials.md) measured 100 simultaneous guests
and 500 batched probes. Neither measures 500 autonomous software agents.
Track time to first useful result, queue delay, model cost per accepted
change, duplicate attempts, stale acceptances and unnecessary interruptions.

## Delivery gates

1. **Provenance first.** Bind a named check and pinned output to a project,
   commit, dirty changes and command. Detect movement while it runs. Mark
   mutable-host results as observations. Show why two results disagree.
2. **One complete change.** In a disposable checkout reproduce a duplicate
   write, draft a patch, and verify in fresh guests. Demonstrate a passing
   negative control and a failing baseline. The original tree stays identical.
3. **Interrupt the experiment.** Change main, revoke a grant, kill a worker,
   restart the daemon and deliver a late result. No stale acceptance, extra
   effect, lost decision or duplicate active lease is allowed.
4. **Make it programmable.** Render the same plan in Org, Prism and the
   REPL. Round-trip edits without losing prose. Promote a successful outcome
   to a paused job whose next run resolves fresh inputs and permissions.
5. **Earn fleet scale.** Measure mixed workloads across projects with slow
   guests and constrained capacity. Publish concurrency, failures, recovery
   and cost separately from simulated or batched measurements.

The first usability test is simple. After ten minutes away, can a person
tell which revision was tested, what still needs their judgment, and what
they can safely do next without opening a terminal log?
