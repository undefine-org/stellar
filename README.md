# Stellar

**Hand off the work. Keep the decisions.**

Stellar is the programmable environment in which people and agents work
together. It runs on your own computer. An agent can work in a sealed
virtual machine of its own, keeps working after you disconnect and comes
back with a report you can check.

Try the [release audit](https://undefine-org.github.io/stellar/#code),
[inspect 500 guest launches](https://undefine-org.github.io/stellar/#fleet),
[edit the team update](https://undefine-org.github.io/stellar/#team) or
[compare local photos](https://undefine-org.github.io/stellar/#personal).
The [journal](https://undefine-org.github.io/stellar/journal.html) also
has a standalone [executable exercise](research/2612-stellar-together.ec.org).

Stellar keeps terminals and agent jobs running after you disconnect. A local
Enchant daemon owns the terminal sessions, an Org agenda and the history of
each run. Use the Work tab to see what needs attention. Optional ECVM reviews
let an agent edit and test a pull request in an offline guest and return a draft.

## Open Prism on main

From a trusted Git checkout on x86-64 Linux with Nix flakes, run

```sh
nix run github:undefine-org/stellar/main#stellar -- --clean canvas
```

Choose **Today → Run checks**. Open a failed check, pin its output and compare
it with another session. Ask for **focus mode**, preview the change and
try it live. Use [Prism and the private canvas](PRISM.md) to follow your
own tests, inspect agent reports and keep a layout. Clean mode skips
personal settings and disables saving. This feature follows v0.1.0.

**Projects** brings sessions, messages, drafts and Git changes together.
**Inbox** shows where you can unblock work. **Tasks** searches your fleet
and report history. Press **/** to open Prism alongside the current project.
Use **Canvas** to follow live output and save a panel layout per project.

## Hand a project outcome to Prism

Choose **Today → New task**. Inspect the exact files, commands
and builder, then start independent checks. A registered workflow can pause
for a decision, draft a change and retest it in a fresh guest. Open **Today**
on your phone to follow opted-in projects. Publication stays disabled.

Read the [setup and operating guide](OUTCOMES.md), the
[Stellar handoff investigation](research/2612-outcomes-field-journal.md)
or the [design study](research/2612-project-orchestration.md).
This preview requires a trusted ECVM builder. The local canvas works without one.

## Try it without a checkout

On x86-64 Linux with Nix flakes enabled, open a clean workspace.

```sh
nix run github:undefine-org/stellar/v0.1.0#stellar -- --clean attach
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

Stellar is licensed under [EPL-2.0](LICENSE). See [NOTICE.md](NOTICE.md).

## Rebuild the interactive site

The [showcase](site.ec.org) replays real runs in a static page. Build the
Linux package, then collect fresh evidence in disposable workspaces.

```sh
nix build .#stellar
nix develop --command python3 tools/site.py dist/site
```

Open `dist/site/index.html`. The [showcase workflow](.github/workflows/showcase.yml)
checks the [six recorded VM reports](examples/release-desk/run.json)
against the pinned 0.1.0 release. It transfers a live shell and verifies
the session and report with Enchant Scenario. Chromium exercises the four
workflows at five sizes, including duplicate detection on real screenshots.
The site, evidence and screenshots are downloadable workflow artifacts.

To reproduce the [release audit](examples/release-desk), fetch the public
tags and run the following commands from a full Git checkout.

```sh
mkdir -p dist
gh release download v0.1.0 -p '*.tar.gz' -D dist
python3 examples/release-desk/check.py dist/stellar-11b7d5f8917d.tar.gz
```

The original six ECVM guests used the same worker code. To record again,
set the private builder variables in [the fleet trials](research/2612-fleet-trials.md)
and run `examples/release-desk/record.sh`. The three-second hold lets the
recorder witness overlapping guest tasks. The recorded times include the
hold. The guest markers are checked before the machines are released.

The 500 launches and 100-way barrier are independent, earlier measurements.
The photo tool runs three browser workers locally. The examples use
deterministic programs and require no model keys.
