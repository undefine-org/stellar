# How many guests did we actually run?

On 13 December 2026 a four-CPU builder with about 21 GiB of RAM hosted
**100 live ECVM guests at the same time**. We measured readiness of two
independent 50-guest workspaces at a barrier. Each guest checked a staged
file and returned its own index. Both workspaces then executed an additional
command and closed their leases. The daemon's task count rose from 74 to
474 and returned to 74. Available host memory moved from 9,919 MiB to
7,968 MiB and back to 9,904 MiB. Those figures include other host activity.

## Throughput and wait time

We also ran 620 short guest probes in three separate trials. Each workspace
asked for 20 guests at a time and retried the same launch identity. We
checked every returned identifier, exit status and output, released all
leases and checked that the workspace was empty before the next batch.

| Total probes | Batches | Median ready | 95th percentile | Sum of batch waits |
| ---: | ---: | ---: | ---: | ---: |
| 20 | 1 | 2,321.5 ms | 12,031 ms | 12.63 s |
| 100 | 5 | 384.5 ms | 610 ms | 32.87 s |
| 500 | 25 | 390 ms | 10,616 ms | 209.23 s |

Ready time is the server's elapsed time through completion of the first
command. The final column sums client time from launch through validation,
excluding initial staging and teardown. The 95th percentile uses nearest rank.
Cache state and other builder activity varied. Some guests took over ten
seconds while most took less than one. Investigate that tail before
promising a startup deadline.

The host had about 9.7 GiB available at baseline. At the observed change
of about 19.5 MiB per guest, 500 simultaneous guests would consume nearly
all of that. We preserved headroom for other workloads. A simultaneous
500-guest test needs additional capacity. No paid model calls or external
repository writes were part of this benchmark.

## Repeat on a provisioned builder

Follow [the staging guide](../DEPENDENCIES.md). Run from the repository root.
The last argument to the barrier test reserves 4,500 MiB for the host.
The guard samples memory between workspaces. It cannot enforce a host quota.

```sh
for count in 20 100 500; do
  bash test/live-fleet.sh "$count" 20
done
python3 test/concurrency.py 100 50 4500
```

For the independent scheduler and recovery simulation, run
`nix develop --command test/run-fleet.sh`. For review behavior, including
a real browser inside one guest with a simulated GitHub endpoint, see
[the review guide](../JOBS.md).
