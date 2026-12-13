# Contributing to Stellar

Start from the pinned runtime. Keep site settings in a separate init
namespace. Add public Enchant functions under `stellar/` and exercise them
through a user init. New job actions need denial tests as well as a successful
run. Include restart or handoff coverage for changes to persisted state.

```sh
nix flake check --no-build
nix build .#stellar
nix develop --command test/check.sh "$PWD/result/bin/stellar"
nix build --no-link .#stellar-ecvm .#stellar-desktop .#loom .#loom-workspace
```

The test runner accepts an absolute path to the packaged binary. With
`EC` and `LOOMUX_LIBGHOSTTY_VT` already set to the pinned interpreter and
library, you can also run `test/check.sh "$PWD/result/bin/stellar"` directly.
Use [JOBS.md](JOBS.md) for the opt-in real guest test.

## Source candidates

Commit the reviewed changes, then run `tools/release.sh`. It archives HEAD,
omits generated runtime images and private discussion material, builds the
extracted core, tests it with disposable state and writes the tarball and
checksum under `dist/`. Inspect the inventory with `tar tzf`. For a public
release, repeat on a fresh host, review provenance and notices, and verify
the release destination. No Git history is bundled.

Keep live migration separate from a package build. Rehearse the migration
in [CONFIGURATION.md](CONFIGURATION.md) on disposable state before rollout.
Report the platform and exact failing command when filing a bug. Redact
prompts, terminal contents, tokens and private configuration.

## The interactive book

The Org monograph is executable. Run both routes with
`bash test/tour.sh "$PWD/result/bin/stellar"`. Regenerate its offline HTML
edition with `bash tools/book.sh` using Pandoc 3.7 and check the seating
controls at phone and desktop widths with `python3 test/book.py` and Chromium.

## Release checks

Run `nix develop --command test/check.sh "$PWD/result/bin/stellar"` after
building the core. The suite uses a fixture inbox and loopback peers.
It checks the scheduler with 20, 100 and 500 simulated attempts. See
[the book](research/2612-stellar-together.ec.org) for how to interpret the results.

For a private compositor check, build the desktop package and run
`python3 test/ecwm.py "$PWD/result-desktop/bin/stellar"` after
`nix build .#stellar-desktop -o result-desktop`. This starts ECWM and Foot
directly and needs no user service. The optional full Waypipe scripts
use the user manager. Use a disposable login for those.

For the mobile browser test, install Playwright in a temporary directory
and run `node test/mobile.cjs` with that directory's node_modules on
NODE_PATH and Chromium on PATH. The page uses local fixtures.

## Exercise the private canvas

The main suite runs the executable [history study](research/2612-prism.ec.org)
and [engineering regression](test/engineering.py). To drive Chromium after
building, run the following with Node and Chromium on PATH.

```sh
ui=$(mktemp -d)
npm install --prefix "$ui" --ignore-scripts --no-audit --no-fund playwright@1.66.0
NODE_PATH="$ui/node_modules" CHROME="$(command -v chromium)" python3 test/canvas.py "$PWD/result/bin/stellar"
```

The browser fixture creates a temporary home, Git repository, job agenda
and local model stub. Never upload private workspace URLs or terminal traces.
