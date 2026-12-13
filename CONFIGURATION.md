# Configure Stellar with Enchant

`stellar init-config` writes a starter without overwriting an existing file.
The daemon looks for `~/.config/stellar/init.ec` first, then `init.ec.org`.
Set `STELLAR_INIT` to an absolute path before starting the daemon to select
another entry point. To create a literate starter, run

```sh
STELLAR_INIT="$HOME/.config/stellar/init.ec.org" stellar init-config
```

## Compose an init file

The directory containing init joins Enchant's load path. The daemon evaluates
init with `ec.sys/load-file`. Enchant resolves ordinary namespace imports.
A personal `init.ec.org` might contain this section.

```org
* My workbench
#+begin_src ec
(ns my.init
  (:require [stellar.workspace :as workspace]
            [stellar.jobs :as jobs]
            [my.preferences :as prefs]))

(workspace/configure! prefs/defaults)
(workspace/command! :hello
  {:doc "Say hello" :category :work
   :fn (fn [] (workspace/notify! "Hello from Stellar"))})
(jobs/install! "reviews.ec.org")
#+end_src
```

Put the following in `my/preferences.ec` beside the init file. A module
can also be a `.ec.org` file with lowercase `ec` or `enchant` blocks.

```clojure
(ns my.preferences)
(def defaults
  {:triage {:projects :created :sessions :urgency}
   :tools {"git" "git" "gh" "gh" "claude" "claude-code"}})
```

A site can supply its own namespace in the same way. The Workstation
configuration supplies directory and inbox functions, a model and a Team
Machine endpoint. The standalone inbox stores local messages in
`~/.config/stellar/inbox.jsonl`. Extend the workspace with `hook!`, `card!`
and `command!`. Only explicitly exported `mobile-forms!` are meant for paired
devices. Keep credentials out of forms and prompts.

`stellar reload-init` reevaluates the entry point. A failed reload restores
managed registrations, providers and job policies. It cannot undo arbitrary
effects performed by trusted code. Enchant caches required modules. For a
changed module, run `(ec.sys/load-file (ec.sys/source-path "my.preferences"))`
in the daemon REPL, then reload init. Keep activation calls in init.

## Edit the agenda

`jobs/install!` reads one Org document relative to init, by absolute path or
under `~/`. It parses headings as data. Never require a shared agenda as a
module. Init and imported namespaces run with your account's privileges.
The example above grants no jobs permission to execute.
See [JOBS.md](JOBS.md) for scoped grants and the trusted local option.

With a running daemon and an installed agenda, type `stellar settings` in
another terminal. Choose **n** to create a named, paused example. Use **l**
to set a limit, **a** to choose from the access modes permitted by your
trusted init and **h** to read previous reports and events. A job needs
explicit MAX_LIVE and ALLOW fields to edit those properties. Enabling a job
or selecting a write permission prompts for confirmation. Press **q** to
leave. Saving a change checks the revision you saw before writing.

In the attached workspace, open Alt+x and choose `job-settings`. Press n to append a paused example.
Its schedule starts in 2099. Review its properties and source before enabling
it. The example needs a trusted local agenda to run. Use j/k to change jobs, p/e to pause or
enable, +/- to edit an explicit MAX_LIVE property and d to clear an explicit
ECVM ALLOW property. Use s for source, r to refresh and u to undo the last
matching edit. Use U to redo it. The card shows the effective concurrency and publication
policy. Use the Org source to edit prompts and schedules.

The CLI uses the document revision returned by `stellar jobs list`.
Create a paused example with `stellar jobs new ID REV`.
Run `stellar jobs limit ID 2 REV` or `stellar jobs draft ID REV`.
The pause, enable, undo and redo commands use the same ID and revision arguments.
Stale edits are rejected. Refresh before trying again.

## Migrate from Loomux

Start with `stellar --clean attach`. Keep the old daemon and its state intact.
Copy trusted settings selectively to the new profile. Replace checkout-specific
bootstrap scripts with namespace imports. Use `STELLAR_SESSION` and
`STELLAR_SOCKET` for explicit overrides. Use one scheduler per state directory.
A second socket alone does not isolate the job history. The packaged
daemon records local process ownership and refuses a competing scheduler.
A successful handoff re-reads the run history before accepting new actions.
This guard assumes one Linux host and private, local state storage.

Inspect old queued runs before requeuing them. Stellar needs a frozen
`admission.json` and refuses to reconstruct missing inputs from today's agenda.
Run folders live under `~/.local/state/stellar/runs`. Reconcile any
`review.attempt` with GitHub before starting a replacement. Disable the old
schedule before enabling its replacement. For rollback, pause the new
schedule, inspect outstanding effects, then resume the previous scheduler.

## Optional model

For generated titles, configure `STELLAR_MODEL_URL`, `STELLAR_MODEL_KEY` and
`LOOMUX_HARNESS_MODEL` in the daemon environment. The HTTP client is intended
for a trusted local gateway. Keep plaintext credentials off remote networks.
Legacy DeepSeek environment settings are also recognized. Agent programs use
their own authentication. `stellar --clean` skips user init and uses a separate
session. It still runs as your account.

## Live preferences

[Prism](PRISM.md) can preview a change without evaluating generated code.
In the live REPL (Ctrl+g then :), apply a partial map directly.

```clojure
(stellar.core/tune! {:theme "light" :rail 32 :sessions :urgency})
```

The public namespace also exposes `stellar.workspace/tune!` and
`stellar.workspace/at` (transaction and Unix milliseconds). Theme accepts
`"light"` or `"dark"`. Rail accepts 18 through 80 columns or `:auto`.
Projects accept `:created`, `:name` or `:urgency`. Sessions accept
`:created`, `:opened` or `:urgency`.

**Keep on startup** creates `prism/preferences.ec.org` beside init.
It contains an ordinary `prism.preferences` namespace and a literal
`settings` map. Stellar reads its managed format after init on startup
and reload. It refuses unexpected contents and conflicting saves. Move
the file aside and reload init to return control to init. Keep handwritten
functions in init. A custom sort function locks that control and disables
preference saving. **Save layout** writes `prism/canvas.json` separately.

## Project workflows

Use [stellar.project/register!](OUTCOMES.md) from a trusted init. A committed PROJECT.org provides project notes. It cannot grant permissions.
