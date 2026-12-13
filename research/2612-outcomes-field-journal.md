# What survived a handoff?

13 December 2026 · Stellar engineering journal

## The failure

A command can finish and still fail. Our three Git checks correctly
identified a trailing whitespace error, then a daemon handoff lost the
failure. I checked the PID first. The original shell survived. The
terminal metadata carried the word “done” and dropped the nonzero exit.

I added an assertion to the packaged engineering test that the same failed
session should still be the first item needing attention after transfer.
It failed on the earlier build.

## Running Stellar against Stellar

I cloned main into a disposable directory. A personal project registration
admitted one file, the multiplexer implementation. The ECVM baseline
inspected the serializer and receiver for the two missing exit fields.
An independent control confirmed the pre-existing state field.

The first launch returned no usable receipt. The journal said uncertain.
I tested the staged workspace independently, then used a new trial workspace.
The baseline exited 1 with the expected marker. The control exited 0.
A deterministic pair of exact edits produced the draft. A fresh guest
verified the two fields and exited 0. I checked the exported patch with
Git, applied it in development and reran the behavioral regression. The
same shell and failed check now survived. See [the fix](https://github.com/undefine-org/stellar/commit/d2247fa).

The guest check inspected source. The separate packaged test established
the behavior. I identified the defect and supplied the recipe. An
autonomous model did not discover this bug.

## A second trial

The repeatable [live test](../test/live-outcome.py) creates an order
service with a serial retry defect. A control uses distinct keys. I stopped
the daemon at the product question and restarted it. The decision survived.
The phone handler rejected a different caller and an older version. It
accepted the owner's current choice. I exercised the handler through the
private test daemon. Device networking was outside this test.

A loopback model stub proposed a structured edit. Another turn reviewed
the draft. A fresh ECVM guest ran the regression. Git accepted the exported
patch in check mode. I moved HEAD with an empty commit and export failed.
The source under test stayed untouched. The stub proves the protocol,
without measuring a provider's reasoning or price.

## Scaling the queue

The [load exercise](../test/outcome-fleet.py) uses the SQLite journal,
scheduler, dependency rules and leases. It substitutes deterministic task
receipts for guest execution and model calls. One of eight projects has
slower tasks. Capacity is 12 overall and two per project.

| Outcomes | Unique leases | Peak tasks | Wall time | Journal |
|---:|---:|---:|---:|---:|
| 100 | 500 | 12 | 12.48 s | 0.9 MiB |
| 500 | 2,500 | 12 | 71.44 s | 4.3 MiB |

All outcomes reached review. An earlier pass took 11.98 s and 68.21 s.
The revised scheduler indexes the latest records and mobile projections
but these two trials establish no speedup. Real receipts are larger.
The separate [guest trial](2612-fleet-trials.md) measured 100 concurrent
ECVM guests. Neither experiment establishes 500 concurrent agents.

## Mobile and production limits

I drove Today at 320, 390, 430 and 768 pixels. Separate phone tests cover
sessions, terminal controls, inbox and the agent feed. I built a local
Android test APK with the native libraries for ARM64 and x86-64 and a
disposable key. CI builds the Android WebView shell and unsigned iOS shell.
Physical devices, production signing, long-running builder loss and a
production model provider need separate qualification.

The implementation currently uses one configured builder, explicit project
workflows, a single candidate and an optional set of independent checks.
It does not synthesize arbitrary execution graphs, automatically repair
failed drafts, provision builders, or perform external publication.
The scheduler needs a timer for recurring work and deliberate reconciliation
after a lost worker. Treat this as a supervised, draft-only rollout.
