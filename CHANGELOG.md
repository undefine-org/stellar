# Unreleased

- [Project outcomes](OUTCOMES.md) add scoped ECVM checks, decisions, draft verification, revision-aware export and paused Org workflows.
- Today brings project progress and optional owner decisions to the mobile app.
- Failed command status now survives terminal handoff.

- Open the private canvas with `stellar canvas`. [Prism](PRISM.md) finds
  work, runs parallel Git checks, compares snapshots and previews live changes.
- Track named commands with `stellar prism check NAME -- PROGRAM ARGS`.
- Query display history by revision and effective time. Keep preferences
  and panel layout independently.
- Stellar’s original code now uses EPL-2.0. Earlier releases retain their
  published licenses.

# Stellar 0.1.0

13 December 2026 · x86-64 Linux · AGPL-3.0-only

[Try the interactive book](https://undefine-org.github.io/stellar/journal.html) or run the
same exercise with two actual offline workers on a machine with Nix flakes.

```sh
nix run github:undefine-org/stellar/v0.1.0#stellar -- tour
```

- Keep terminal sessions and run evidence across disconnects.
- Configure your environment with ordinary Enchant namespaces. Use Org as a
  readable agenda and `stellar settings` to create a paused example, change
  concurrency, choose permitted review actions and inspect reports.
- Use a separate ECVM guest to test a change. Trusted configuration bounds
  what the agenda can request. GitHub writes require explicit grants.
- Recover attempts from sequenced records. Inspect an uncertain publication
  before retrying it.

The terminal core and the tour need no VM builder, GitHub token or model
subscription. The optional desktop uses a separately pinned ECWM compositor.
Real VM reviews need a configured builder and authenticated clients. See
[setup](https://github.com/undefine-org/stellar/blob/v0.1.0/DEPENDENCIES.md).

The release includes a source archive and checksum. It omits private
Workstation settings, prebuilt browser images and mobile binaries.
The [fleet measurements](https://github.com/undefine-org/stellar/blob/v0.1.0/research/2612-fleet-trials.md)
cover lightweight guest probes. Model concurrency and real PR throughput
remain unmeasured.
