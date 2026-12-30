# Results: VM placement and migration

Keep completed copies and raw environment evidence private. Use **Pass**,
**Fail**, **Blocked** or **Not run** for each result. A CLI pass does not verify
the web console. The full case passes only when both the requested move (test 4)
and the automatic move (test 5) pass.

Date: ______   Presenter: ______   Administrator: ______
OCP: ______   Virtualization: ______   Descheduler operator: ______

## Customer observations

| Test | Expected result | Web console result | CLI result | Evidence / notes |
| --- | --- | --- | --- | --- |
| 1. Approved host | placement-01 starts on Worker A | | | |
| 2. Separation | Three spread VMs use three approved workers | | | |
| 3. Impossible rule | negative-01 stays unscheduled; FailedScheduling appears | | | |
| 4. Requested move | Person-requested migration succeeds to Worker B (required for the full result; **Not run** only in a shortened exercise) | | | |
| 5. Predictive | Node-affinity candidate appears; VM stays on SOURCE | | | |
| 5. Automatic | Node-affinity request causes a new cluster-created migration to TARGET | | | |
| 5. Continuity | Same boot and running-instance IDs; uptime increases; VM healthy | | | |
| CPU-load balancing | Outside this walkthrough | Not run | Not run | Optional separate evaluation |
| **Full case** | Tests 1–5 pass, including **both** migrations | | | |

## Automatic-migration evidence

| Value | Before | After |
| --- | --- | --- |
| Worker | | |
| VM UID | | |
| Running-instance (VMI) UID | | |
| Guest boot ID | | |
| Guest uptime and observation time | | |
| Automatic migration name / phase | No new automatic migration | |

## Running VM anti-affinity

Use the [follow-up walkthrough](RUNNING-ANTI-AFFINITY.md). Keep the filled
values and raw logs private.

| Check | Result or evidence |
| --- | --- |
| Part A: rule saved on each VM template and read back on the VM instance | |
| Part A: rule on each existing launcher, and whether the pair stayed on the same worker | |
| Part A requirement: did the rule edit alone cause the descheduler to live-migrate one VM while both guests stayed up? | |
| Part B: mover rule and matching peer label present on current launchers after lab preparation | |
| Part B: Predictive nominated only the mover under inter-pod anti-affinity | |
| Part B: new automatic migration Succeeded, mover changed workers, peer stayed put | |
| Part B: same mover boot ID, increased uptime, same running-instance IDs | |
| Descheduler and fixture settings restored | |

## Administrator sign-off

| Required checkpoint | Confirmed / evidence |
| --- | --- |
| Preflight complete on this cluster: versions/APIs, source capacity, storage, permissions, nodes and object owners | |
| Exclusive lab namespace and PriorityClass identities recorded; VM disks prepared | |
| Actual placement launcher priority/class and Ready/LiveMigratable/AgentConnected verified | |
| Original shared-descheduler configuration saved before editing | |
| Predictive: background evictions, both priority filters, namespace handling, limits and HCO health verified | |
| Immediately before Automatic: full priority and force-annotation inventories repeated; lab pods checked | |
| Automatic move attributed to RemovePodsViolatingNodeAffinity; no manual request substituted | |
| Returned to Predictive immediately after success or stop condition; dry-run mode verified | |
| Original shared settings restored with guarded readback, or newly created CR removed with UID check | |
| Lab reset or cleanup completed; retained storage handled according to reclaim policy | |
