# Results: load-aware automatic live migration

> Record one result per run. Use **Pass**, **Fail**, **Not demonstrated**
> (no move within the bounded window), **Blocked** (a prerequisite or
> approval missing) or **Not run**. Keep completed copies private.

Date: ______   Participant: ______   Administrator: ______
OCP: ______   Virtualization: ______   Descheduler Operator: ______

## Approvals

| Item | Who / when |
| --- | --- |
| Descheduler owner: five fields changed and restored; other writers paused | |
| Cluster owner: soft-taint hints affect all new pods during the window | |
| VM owner: movable VM restarted before the test and after it | |
| Load plan fixed (competitors, type, 900 s) | |
| Destination may be any eligible worker | |

## Preflight

| Check | Result |
| --- | --- |
| `KubeVirtRelieveAndMigrate` in the profile list; all `dev*` fields in the schema | |
| Host: `/proc/pressure/cpu` readable on every worker; any updated pools completed their rollout | |
| Monitoring: CPU pressure series present for every worker | |
| Operator: `/proc/pressure/cpu` readable inside the descheduler operator | |
| Two eligible VM hosts and platform-owner approval for any dual-role hosts | |
| Server dry-run of the Predictive patch showed exactly the five values | |
| Operator: no Degraded, no PSI message; HCO Available, not Degraded, not Progressing; HCO descheduler metric 0 | |
| Generated policy: `--dry-run=true`, interval 30s, background evictions on, `priorityThreshold` -999999999 in every evictor, limits 1/1 | |
| Deviation threshold values and Prometheus query (copied from the policy) | |
| Isolation check clean (before setup / before Automatic) | / |

## VMs

| Role | VM and project | vCPU / RAM | Node at start | Notes |
| --- | --- | --- | --- | --- |
| Movable | | | SOURCE: | Class `load-leveling-evictable`; restart time: |
| Competitor 1 | | | | Load: |
| Competitor 2 | | | | Load: |

Agreed TARGET: ______   Helpers in: `/usr/local/bin` / `~/poc-bin`

## Observations

| Item | Value |
| --- | --- |
| Movable VM boot ID / uptime / UTC time before | |
| Optional baseline `poc-sysbench cpu 30 120 1` (events/s) | |
| Load start time; `poc-load status` RUNNING time | |
| Combined metric per node: before load / loaded / after move while load continues (SOURCE, TARGET, others) | |
| Predictive: time of first candidate; pod named; plugin; other pods named (must be none) | |
| Automatic start time (`automatic-start.txt`) | |
| Log: `evictionRequests` / `evictedPods` | |
| Migration name, created time, phase | |
| Source → destination; destination was TARGET? | |
| Time returned to Predictive; `--dry-run=true` back | |
| VMI UID before / after | |
| Boot ID / uptime after | |
| `Ready` and `LiveMigratable` after | |
| Optional recovery `poc-sysbench cpu 30 120 1` (events/s) | |
| Load stopped time | |

## Restore

| Item | Result |
| --- | --- |
| Restore patch applied; five fields match snapshot (mode: snapshot / kept Predictive, owner decision) | |
| Soft taints same as before the test | |
| Movable VM field(s) removed; second restart time | |
| PriorityClass deleted (UID matched, no users) | |
| Owner confirmed hand-back | |

## Result

**Pass / Fail / Not demonstrated / Blocked / Not run**: ______

Pass needs a Predictive log naming only the movable pod and an Automatic log
with one eviction request. The cluster must create one migration for that VM
after Automatic starts. It must reach `Succeeded` on a different node, with
the same VMI UID and boot ID, increased uptime, and Ready and LiveMigratable
conditions restored.

Notes: ______
