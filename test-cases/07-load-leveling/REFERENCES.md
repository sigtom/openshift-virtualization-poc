# Sources and applicability

> The settings follow the OpenShift 4.21 sources below. The console navigation
> and Predictive patch dry run were checked on 4.22. Check the operator schema
> and preflight conditions for your cluster before running the test.

## Primary sources

| Topic | OpenShift 4.21 | OpenShift 4.22 | Used for |
| --- | --- | --- | --- |
| Managing VMs, section *Enabling descheduler evictions on virtual machines* | [4.21](https://docs.redhat.com/en/documentation/openshift_container_platform/4.21/html/virtualization/managing-vms) | [4.22](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/virtualization/managing-vms) | Profile, `dev*` settings, PSI requirement, interval |
| Descheduler, modes, `thresholdPriority`, eviction limits | [4.21 Nodes](https://docs.redhat.com/en/documentation/openshift_container_platform/4.21/html/nodes/controlling-pod-placement-onto-nodes-scheduling) | [4.22 Nodes](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/nodes/controlling-pod-placement-onto-nodes-scheduling) | Predictive/Automatic, priority guard |
| Live migration | [4.21](https://docs.redhat.com/en/documentation/openshift_container_platform/4.21/html/virtualization/live-migration) | [4.22](https://docs.redhat.com/en/documentation/openshift_container_platform/4.22/html/virtualization/live-migration) | Migration status, eviction strategy |
| HCOMisconfiguredDescheduler alert | [runbook](https://github.com/openshift/runbooks/blob/master/alerts/openshift-virtualization-operator/HCOMisconfiguredDescheduler.md) | same | HCO acceptance check |
| Kube Descheduler Operator source | [release-4.21](https://github.com/openshift/cluster-kube-descheduler-operator/tree/release-4.21) | [release-4.22](https://github.com/openshift/cluster-kube-descheduler-operator/tree/release-4.22) | How the profile is rendered (thresholds, query) |
| Upstream descheduler `LowNodeUtilization` | [README](https://github.com/kubernetes-sigs/descheduler#lownodeutilization) | same | Deviation thresholds, evictor filters |
| Linux PSI | [kernel documentation](https://docs.kernel.org/accounting/psi.html) | same | What CPU pressure means |

## Settings used

| Field | Value | Note |
| --- | --- | --- |
| `profiles` | `[KubeVirtRelieveAndMigrate]` | Background evictions are part of the profile; no separate fallback profile is used |
| `devActualUtilizationProfile` | `PrometheusCPUCombined` | Combines CPU utilization and CPU pressure. Not a plain CPU % |
| `devDeviationThresholds` | `AsymmetricLow` | Relative to the cluster average of that metric. Read the actual values from the generated policy |
| `devEnableSoftTainter` | `true` | Cluster-wide soft scheduling hints on nodes judged busy |
| `deschedulingIntervalSeconds` | `30` | Check frequency, not a migration deadline |
| `thresholdPriority` | `-999999999` | Test-only guard (not in the documented example) |
| `evictionLimits` | node 1, total 1 | Test-only, per descheduling cycle |
| `mode` | Predictive, then Automatic briefly | Test-only sequence |

`dev*` fields are development-stage settings. Use them only when the installed
schema lists them, a server dry-run keeps them, and the operator and HCO report
stable conditions. If not, the test is **Blocked**.

## Out of scope

- The [platform setup](PLATFORM-SETUP.md#c-psi) covers enabling PSI before the
  test, with a separate approved rollout for the affected hosts.
- Swap, memory density, CPU allocation ratio and HCO density changes.
- A memory-based balancing policy. The optional `poc-load start mem` load also
  uses CPU and is not host memory overcommit.

## Related cases

- [Case 01](../01-scheduling-and-migration/ADMIN-GUIDE.md#descheduler-prepare):
  guarded snapshot, Predictive, Automatic and restore pattern (rule-based move).
- [Case 03](../03-cpu-memory-oversubscription/guest-tools/): `poc-load`,
  `poc-sysbench`, `poc-stats` guest helpers reused here.
