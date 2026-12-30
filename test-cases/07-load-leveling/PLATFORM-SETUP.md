# Prepare the platform for Case 07

Use this guide to prepare an OpenShift Virtualization cluster for load-aware
migration. The cluster administrator installs any missing components and
completes any node rollout before the walkthrough. If the
[preflight](ADMIN-GUIDE.md#preflight) already passes, continue to
[test preparation](ADMIN-GUIDE.md#prepare).

Use the **web console** or the equivalent **CLI** for each change. Run CLI
commands from `test-cases/07-load-leveling`. If you use CLI checks, set the
operator namespace once in that terminal:

~~~sh
export DS_NS=openshift-kube-descheduler-operator
~~~

## A. Install the Kube Descheduler Operator

Open **Ecosystem → Installed Operators** (older consoles use **Operators →
Installed Operators**). Select `openshift-kube-descheduler-operator`. Reuse a
**Succeeded** installation. Check the namespace label under **Administration →
Namespaces → openshift-kube-descheduler-operator → Details**.

![Kube Descheduler Operator with Succeeded status](images/01-operator.png)

If the namespace is missing, use **Administration → Namespaces → Create
Namespace**. Name it `openshift-kube-descheduler-operator` and add
`openshift.io/cluster-monitoring=true`. For an existing namespace with no
monitoring label, get the owner’s approval before adding it.

If the package is missing, use **Ecosystem → Software Catalog** (older
consoles use **Operators → OperatorHub**). Select **Kube Descheduler Operator**
from **Red Hat**, choose **Install → A specific namespace on the cluster**,
select the namespace above, and choose the approved channel and **Manual**
approval. Open the Subscription or find **InstallPlan** in **Home → Search**.
Review the package and CSV, then approve the matching pending InstallPlan.

<details>
<summary>Equivalent CLI</summary>

See what is installed before creating anything:

~~~sh
oc get ns "$DS_NS" --show-labels
oc get operatorgroup,subscription,installplan,csv -n "$DS_NS"
~~~

Use each file only if its resource is missing. Reuse the existing OperatorGroup
and Subscription. Check that the Subscription's channel and catalog source
match the approved catalog before using the example.

~~~sh
oc create -f setup/00-descheduler-namespace.yaml
oc create -f setup/01-descheduler-operatorgroup.yaml
oc create -f setup/02-descheduler-subscription.yaml
~~~

If only the monitoring label is missing and the owner approves, run
`oc label ns "$DS_NS" openshift.io/cluster-monitoring=true`.

Review the intended plan before approving it. Replace `INSTALLPLAN_NAME` with
its name:

~~~sh
oc get installplan -n "$DS_NS" -o custom-columns=NAME:.metadata.name,CSV:.spec.clusterServiceVersionNames,APPROVED:.spec.approved
oc patch installplan INSTALLPLAN_NAME -n "$DS_NS" --type=merge -p '{"spec":{"approved":true}}'
oc get csv -n "$DS_NS"
~~~

</details>

**Expected:** Kube Descheduler Operator is **Succeeded**, and the namespace
has the monitoring label. An existing installation can keep its approved
channel and approval strategy.

<a id="b-kubedescheduler"></a>

## B. Create a Predictive instance if needed

Open **Ecosystem → Installed Operators → Kube Descheduler Operator → Kube
Descheduler**. If `cluster` exists, keep its settings and continue. If it is
missing, select **Create KubeDescheduler → YAML view**, paste
[the baseline YAML](setup/03-kubedescheduler-baseline.yaml), and choose
**Create**. This creates a Predictive instance with the standard
`AffinityAndTaints` profile. The test profile is configured
[after preflight](ADMIN-GUIDE.md#predictive).

<details>
<summary>Equivalent CLI</summary>

Confirm the first command returns `NotFound` before you create the instance.
After creating it, check its conditions and the rollout.

~~~sh
oc get kubedescheduler cluster -n "$DS_NS"
~~~

~~~sh
oc create -f setup/03-kubedescheduler-baseline.yaml
oc get kubedescheduler cluster -n "$DS_NS" -o jsonpath='{.spec.mode}{"\n"}{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
oc rollout status deployment/descheduler -n "$DS_NS"
oc get deployment descheduler -n "$DS_NS" -o jsonpath='{.spec.template.spec.containers[0].args}{"\n"}'
~~~

</details>

**Expected for a new instance:** in **cluster → Details**, the conditions show
no degraded state. **Workloads → Deployments → descheduler** is ready, and the
instance is **Predictive** with `--dry-run=true` on the operand.

<a id="c-psi"></a>

## C. Enable pressure stall information (PSI)

PSI is a host kernel setting. The load-aware profile requires it on every
worker. Use the [preflight](ADMIN-GUIDE.md#22-pressure-psi-on-the-vm-hosts-three-separate-checks)
to verify host pressure, Prometheus coverage, and the operator's view.
If those checks pass, proceed to the test. When host PSI is off, add
`psi=1` through a MachineConfig during an approved maintenance window.

### 1. Confirm which nodes will reboot

Open **Compute → MachineConfigPools**. Use **Compute → Nodes → node → YAML**
to find its `machineconfiguration.openshift.io/currentConfig` annotation.
Match it to the pool’s rendered config. Record the pool and the nodes you
expect to roll.

- The worker MachineConfig also reaches custom pools that inherit the
  worker role. Confirm all affected pools before creating it. To target a
  single custom pool, use its verified machineConfig selector.
- If dual-role VM hosts belong to the `master` pool, they need their own
  approved change. Confirm where the descheduler operator runs as well.
- Each affected pool can roll independently. Use one pool at a time. If one
  template would affect several pools, agree with the owner on a rollout that
  keeps the other pools from rolling concurrently before you create it.
- Check that the cluster, pools, and etcd are healthy. Confirm that VMs
  have eligible migration targets with headroom. For VMs that cannot
  live-migrate, agree how they will stop and recover in the window.
- Check disruption budgets on affected nodes. A single-instance application
  with zero allowed disruptions can block a drain. Arrange a supported
  failover or an approved shutdown in the maintenance plan before starting
  that pool.

<details>
<summary>Equivalent CLI</summary>

Set `NODE` to an affected node and repeat the pod check for each
member of the pool.

~~~sh
oc get mcp -o custom-columns='POOL:.metadata.name,CONFIG:.status.configuration.name,PAUSED:.spec.paused,MAXUNAVAILABLE:.spec.maxUnavailable'
oc get mcp -o yaml
oc get nodes -o custom-columns='NODE:.metadata.name,CURRENT:.metadata.annotations.machineconfiguration\.openshift\.io/currentConfig'
oc get co machine-config etcd
oc get pods -n "$DS_NS" -o wide
oc get vmim -A
oc get pdb -A
oc get pods -A --field-selector "spec.nodeName=$NODE" -o wide
oc get vmi -A -o json | jq -r '.items[] | [.metadata.namespace, .metadata.name, .status.nodeName, ([.status.conditions[]? | select(.type=="LiveMigratable").status] | first // "Unknown")] | @tsv'
~~~

</details>

### 2. Create the MachineConfig for one pool

Open **Compute → MachineConfigs → Create MachineConfig**. You can also use
**+ → Import YAML**. Paste the approved template and choose **Create**. The
Machine Config Operator will cordon, drain, and reboot the affected nodes.

- For the worker pool, use [worker PSI](setup/10-worker-psi.machineconfig.yaml).
- If the owner approved the control-plane pool, use
  [master PSI](setup/11-master-psi.machineconfig.yaml) in its own rollout.

![Create MachineConfig YAML editor](images/08-machineconfigs.png)

After saving, open the MachineConfig's **YAML** tab and check the argument.

![Applied MachineConfig with the psi=1 kernel argument](images/09-worker-psi-applied.png)

<details>
<summary>Equivalent CLI</summary>

Select one reviewed manifest. Review the dry-run response before creating it.

~~~sh
PSI_FILE=setup/10-worker-psi.machineconfig.yaml
# For a separately approved master rollout:
# PSI_FILE=setup/11-master-psi.machineconfig.yaml
oc create --dry-run=server -f "$PSI_FILE" -o yaml
~~~

~~~sh
oc create -f "$PSI_FILE"
~~~

</details>

### 3. Verify recovery before starting the next pool

Watch **Compute → MachineConfigPools → pool** and **Compute → Nodes**. Check
that the pool selected the new MachineConfig and every affected node is
**Ready** on the new rendered config. Verify the workloads recovered under
**Virtualization → VirtualMachines**. Stop if an unexpected pool starts
updating or if a pool or node degrades.

<details>
<summary>Equivalent CLI</summary>

Set `POOL` and replace the node placeholder with the actual members you
recorded in step 1. Add additional node names as needed.

~~~sh
POOL=worker
NODES=(REPLACE_POOL_NODE)
oc get mcp "$POOL"
oc get mcp "$POOL" -o jsonpath='{.spec.configuration.name}{"\n"}{.spec.configuration.source[*].name}{"\n"}'
RENDERED=$(oc get mcp "$POOL" -o jsonpath='{.spec.configuration.name}')
oc get mc "$RENDERED" -o jsonpath='{.spec.kernelArguments}{"\n"}'
oc get nodes "${NODES[@]}" -o custom-columns='NODE:.metadata.name,CURRENT:.metadata.annotations.machineconfiguration\.openshift\.io/currentConfig,DESIRED:.metadata.annotations.machineconfiguration\.openshift\.io/desiredConfig,STATE:.metadata.annotations.machineconfiguration\.openshift\.io/state'
oc get nodes "${NODES[@]}"
oc get vmi -A
oc get vmim -A
~~~

For each affected worker, confirm the effective boot argument and CPU
pressure file. Each check uses a temporary node debug pod.

~~~sh
for NODE in "${NODES[@]}"; do
  oc debug "node/$NODE" -- chroot /host sh -c '
    tr " " "\n" < /proc/cmdline | grep -x "psi=1" &&
    cat /proc/pressure/cpu
  '
done
~~~

</details>

**Expected:** the pool selected the new MachineConfig, shows
`Updated=True`, `Updating=False`, and `Degraded=False`, and every recorded
node is **Ready** with matching current and desired configs. Check that
each host reports `psi=1` and a readable CPU pressure file. Confirm the
affected workloads recovered and no migration is stuck before starting the
next pool. Before the test, repeat the
[PSI preflight](ADMIN-GUIDE.md#22-pressure-psi-on-the-vm-hosts-three-separate-checks)
for every worker, monitoring, and the operator.

If the owner approves a rollback, use **Compute → MachineConfigs → the
object you created → Actions → Delete** or `oc delete -f "$PSI_FILE"` for that
one confirmed file. Removing the kernel argument causes another node rollout.
The setup stays in place for future rehearsals unless the owner requests
rollback.

[Red Hat operator setup](https://docs.redhat.com/en/documentation/openshift_container_platform/4.21/html/nodes/controlling-pod-placement-onto-nodes-scheduling)
and [VM descheduler prerequisites](https://docs.redhat.com/en/documentation/openshift_container_platform/4.21/html/virtualization/managing-vms)
