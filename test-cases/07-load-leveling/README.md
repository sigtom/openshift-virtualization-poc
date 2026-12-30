# Test 07: Load-aware automatic live migration

> **Rehearsal passed on OpenShift 4.22** using shared NFS volumes with
> Filesystem/RWX access. The walkthrough targets 4.21. See the
> [rehearsal result](RUNBOOK.md#rehearsal-result) and record your own run in
> the [results sheet](RESULTS-TEMPLATE.md).

For VMware/vCenter teams asking: *will OpenShift move a VM off a busy host by
itself, the way DRS does?* Competitor VMs add CPU load on one worker. The
descheduler's virtualization profile sees that worker as busier than the
cluster average and asks for one approved test VM to move. OpenShift
Virtualization answers with a live migration. The guest keeps running.

Use Case 07 for the load-driven move. [Case 01](../01-scheduling-and-migration/README.md)
covers placement rules and a live migration you request.

## Choose your guide

| Your role | Open this |
| --- | --- |
| Participant | **[Start the walkthrough](RUNBOOK.md)** with console paths, matching CLI and expected results |
| Cluster administrator | [Platform setup](PLATFORM-SETUP.md), then [prepare and run the case](ADMIN-GUIDE.md#prepare) |
| Everyone | [Record results](RESULTS-TEMPLATE.md) and [sources](REFERENCES.md) |

## What the test shows

| Familiar VMware idea | OpenShift equivalent |
| --- | --- |
| DRS load balancing | Descheduler profile `KubeVirtRelieveAndMigrate` |
| DRS "manual / recommendations" level | Descheduler mode **Predictive** (no evictions; soft hints can still apply) |
| DRS "fully automated" level | Descheduler mode **Automatic** |
| vMotion | Live migration (`VirtualMachineInstanceMigration`) |

Descheduler settings used (Red Hat 4.21 *Enabling descheduler evictions on
virtual machines*), plus test-only limits:

| Field | Value | Meaning |
| --- | --- | --- |
| `profiles` | `KubeVirtRelieveAndMigrate` | Virtualization load-aware profile; evictions become live migrations |
| `devActualUtilizationProfile` | `PrometheusCPUCombined` | Node metric from Prometheus that **combines CPU use and CPU pressure**. It is not a plain CPU percentage |
| `devDeviationThresholds` | `AsymmetricLow` | A node is "too busy" when its metric is above the **cluster average** by a small margin. It is relative, not an absolute host CPU % |
| `devEnableSoftTainter` | `true` | Adds soft "avoid if possible" hints to busy nodes. These affect **all** new pods in the cluster |
| `deschedulingIntervalSeconds` | `30` | How often it checks. Not a deadline for a move |
| `thresholdPriority` | `-999999999` | Test guard: only pods below this priority may be evicted |
| `evictionLimits` | node 1, total 1 | At most one eviction per node and in total **per cycle** |

The profile needs **PSI** (Linux pressure stall information) on **every
worker**. The [platform setup](PLATFORM-SETUP.md) shows how to install the
descheduler and enable PSI, when needed, using the web console and CLI.

## Boundaries

- No fixed trigger point is promised. Load at "80 % CPU" does not by itself
  cause a move; what counts is the combined metric relative to the other nodes.
- A move is not guaranteed within any time. The test watches for 5 minutes,
  then records **Not demonstrated** rather than adding more load.
- The descheduler configuration is **shared by the whole cluster**. The
  administrator snapshots it, changes only five fields, and restores them.
- Existing VMs are preferred. The one **movable VM** needs a reserved priority
  class, set while it is stopped (an approved restart before the test).
- Guest tools are reused from [Case 03](../03-cpu-memory-oversubscription/guest-tools/)
  (`poc-load`, `poc-sysbench`); nothing is copied here.
- Finish any required host rollout before starting the test. Keep swap and
  memory-density settings as found.

## Files

| File | Purpose |
| --- | --- |
| `descheduler/07a-predictive.patch.json` | Guarded patch: test settings in Predictive mode |
| `descheduler/07b-automatic.patch.json` | Guarded patch: Predictive to Automatic, only if all test values still match |
| `descheduler/07c-back-to-predictive.patch.json` | Return to Predictive at once |
| `descheduler/07d-restore-touched-fields.jq` | Builds the guarded restore patch from the snapshot |
| `priorityclass/load-leveling-evictable.yaml` | Reserved class for the one movable VM |

Apply only the file an administrator step names, never the whole folder.
