# Building Stellar

The flake targets x86-64 Linux. `flake.lock` fixes the input revisions and
content hashes. `package.nix` builds each launcher. The core includes the
native Enchant interpreter, libghostty-vt for terminal emulation, Bash,
coreutils and util-linux. A working Linux PTY and Unix sockets are required.

| Output | Use |
| --- | --- |
| `stellar` (default) | Terminal, jobs, local inbox, daemon and control client |
| `stellar-ecvm` | Native review and desktop adapters for the separately staged ECVM SDK |
| `stellar-desktop` | Stellar plus the ecwm compositor and optional desktop integrations |
| `enchant-sdk` | Matching Enchant source for private guest staging |
| `enchant-native` | Interpreter used by the packaged entry point |
| `loom-mux`, `loom`, `loom-workspace` | Compatibility launchers |

The standalone daemon needs no Station service. GitHub review jobs require
additional host software and a provisioned ECVM builder. See [JOBS.md](JOBS.md).
The desktop, Android and iOS trees are separate development targets. The
core source archive excludes prebuilt browser and mobile runtime images.

## Enchant

The core follows the Enchant flake at `ac10a16e8` (0.61.6). Nix builds
the upstream interpreter and its standard libraries together. Upstream now
provides descriptor storage, terminal adoption and TCP peer lookup.
Stellar applies no local runtime patches.
The separate ecwm compositor still uses `5400a6e8d`, selected through
`nix/enchant-source.nix` and three compositor patches. Recheck PTY adoption
and live handoff on every runtime upgrade.

The public namespaces are `stellar.workspace` and `stellar.jobs`.
Implementation namespaces are under `stellar.core`. The daemon entry point
is `loom-mux/loom_mux.ec`. The package assembles its module tree from these
sources. Selected legacy init functions are forwarded by `compat/loom`.
The compositor and guest have their own runtime versions and load paths.


## Staging the optional ECVM service

Both launchers locate the shared SDK and Stellar adapters automatically.
For the VM exercises, use a trusted builder you administer. This creates a
private release directory on that machine. It leaves the active service in
place. Replace `my-builder` with its SSH alias.
```sh
nix build .#enchant-sdk -o result-sdk
nix build .#enchant-native -o result-runtime
export STELLAR_ECVM_SDK="$PWD/result-sdk/packages/ecvm"
export STELLAR_ECVM_HOST=my-builder
export ECVM_BUILD_HOST="$STELLAR_ECVM_HOST"
export ECVM_NATIVE_BIN="$PWD/result-runtime/bin/enchant-native"
export ECVM_BUILD_RELEASE=$(bash tools/stage-ecvm.sh)
"$STELLAR_ECVM_SDK/scripts/check-workspace"
```

The staging helper copies the read-only SDK into temporary storage and
updates two ecinit Nix imports for the 0.61.6 namespace change. It never
modifies the installed runtime or the shared builder service.

See `result-sdk/packages/ecvm/README.md` for builder prerequisites.
Pass the Stellar host and release path to the daemon. For source tests
also export `LOOM_TUI_EC="$ECVM_NATIVE_BIN"`. See [JOBS.md](JOBS.md).
