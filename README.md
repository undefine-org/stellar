# Stellar

**The programmable environment in which people and agents work together.**

Try the [interactive demo](https://undefine-org.github.io/stellar/), open [A seat for everyone](https://undefine-org.github.io/stellar/journal.html), read the [executable book](research/2612-stellar-together.ec.org) or run
`nix run .#stellar -- tour` from the checkout. Decide how to seat thirty
people in a room with twenty-four chairs. The book itself runs the helper.

Stellar keeps terminals and agent jobs running after you disconnect. A local
Enchant daemon owns the terminal sessions, an Org agenda and the history of
each run. Use the Work tab to see what needs attention. Optional ECVM reviews
let an agent edit and test a pull request in an offline guest and return a draft.

## Try it without a checkout

On x86-64 Linux with Nix flakes enabled, run the offline exercise.

```sh
nix run github:undefine-org/stellar/v0.1.0#stellar -- tour
```

See the [release notes](CHANGELOG.md) and [real VM trials](research/2612-fleet-trials.md).

## Try the Linux core

On x86-64 Linux with Nix flakes enabled, run these commands in the checkout.

```sh
nix build .#stellar
./result/bin/stellar --clean attach
```

The clean session skips personal init. From another terminal, run
`./result/bin/stellar --clean tabs` to inspect it and
`./result/bin/stellar --clean shutdown` to end it. For normal use,
put `result/bin` on PATH, run `stellar init-config` and `stellar attach`.
Open the command palette with Alt+x. Run `stellar doctor` against the daemon
to inspect the loaded config and tools. `stellar setup` previews optional
tools without installing anything.

## Run a job without a model

```sh
nix develop --command python3 test/release.py "$PWD/result/bin/stellar"
```

This demonstration copies [an offline workspace](examples/offline) to a temporary
home, edits and undoes a job setting, runs a detached worker, and transfers a live
shell to a second daemon. It also exercises review permissions with substitutes
for GitHub, Git and Claude. No subscription, display server or VM host is needed.

In your own session, `stellar ls` lists tabs, `stellar attach ID` selects one
and `stellar stop ID` closes it. `stellar jobs list` shows active policy,
`stellar jobs preview ID` shows inputs, and `stellar jobs runs` shows results.
Use `stellar jobs run ID` for active jobs without an external source.

## Set up a workspace

- [Configuration](CONFIGURATION.md) covers Enchant namespaces, literate init, live editing and migration.
- [Autonomous reviews](JOBS.md) covers permissions, revocation and guest setup.
- [Dependencies](DEPENDENCIES.md) lists package boundaries and builder setup.
- [Contributing](CONTRIBUTING.md) explains how to test and package a change.

Stellar 0.1.0 uses a single scheduler per profile. The desktop and ECVM adapters are
optional. Existing personal configurations can still import selected functions from
`loom.mux` and `loom.mux.jobs` through compatibility modules.
Read the [implementation plan](research/2612-stellar-plan.ec.org),
[The life of a run](research/2612-the-life-of-a-run.ec.org) and
[Unified execution in Stellar](research/2612-unified-execution.ec.org)
for the proposed fleet and application architecture.

Stellar is licensed under [AGPL-3.0-only](LICENSE). See [NOTICE.md](NOTICE.md).

## Rebuild the interactive site

The [showcase](site.ec.org) replays real runs in a static page. Build the
Linux package, then collect fresh evidence in disposable workspaces.

```sh
nix build .#stellar
nix develop --command python3 tools/site.py dist/site
```

Open `dist/site/index.html`. The [showcase workflow](.github/workflows/showcase.yml)
uses Enchant Scenario to check the first and revised seating reports. It
also transfers a live shell between Stellar processes and compares the shell
ID and report digest. The job exercises both demos in Chromium and saves
the site, `scenario.json` and screenshots as a workflow artifact.
