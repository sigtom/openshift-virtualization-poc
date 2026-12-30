# Administrator guide: load-aware automatic live migration

> The [rehearsal](RUNBOOK.md#rehearsal-result) passed on OpenShift 4.22 with
> shared Filesystem/RWX volumes. This guide targets OpenShift 4.21. Use your
> own values when you run the case.

Use this guide before the session and at the marked checkpoints in the
[walkthrough](RUNBOOK.md). Start with [platform setup](PLATFORM-SETUP.md) to
check the operator and host pressure. The setup guide includes the console
and CLI steps to add any missing prerequisite.

For VMware admins: the **descheduler** is a policy-driven placement review that
runs on a timer, and this test shows DRS-like behavior. A **worker** is the
equivalent of an ESXi host. **Predictive** logs a proposed move. In
**Automatic**, the descheduler can request eviction of the approved VM's
launcher pod, which starts a live migration when the VM is eligible.

Each stage gives the **web console path first**, then the equivalent CLI in a
collapsed block, then the **expected result**. Where no console equivalent
exists, the text says so.

| When | What to do |
| --- | --- |
| Before the session | [Set up the platform](PLATFORM-SETUP.md), [session values](#session), [approvals](#approvals), [preflight](#preflight), [choose and prepare VMs](#vms) |
| Before walkthrough step 3 | [Snapshot and Predictive settings](#predictive) |
| Walkthrough step 4 | [Predictive candidate check](#candidate) |
| Walkthrough step 5 | [Fresh isolation and Automatic](#activate) |
| As soon as a migration starts | [Back to Predictive](#back) |
| After the session | [Restore](#restore) and [cleanup](#cleanup) |

The administrator makes the cluster changes. Participants watch the VM and
run the agreed guest commands from the walkthrough.

Finish any [platform setup](PLATFORM-SETUP.md) before the test window.
During the test, keep host configuration, swap and memory density as found.
Never `oc apply`/`oc replace` the whole KubeDescheduler. Stop on any failed
check; do not work around it. Commands use `oc`, `virtctl`, `jq` and standard Linux tools
from a jump host, run from `test-cases/07-load-leveling` in Bash.

Use the console to find resources, review settings and watch results. Use the
guarded CLI patches for changes to the VM template and shared policy.

<a id="prepare"></a>

## Preparation checklist

- [ ] [Platform setup](PLATFORM-SETUP.md) complete or prerequisites already met.
- [ ] Written approvals from section 1, including the soft-taint effect.
- [ ] Preflight (section 2) passed: PSI configuration, metric visibility and operator admission.
- [ ] Movable VM prepared and restarted **before** the session (section 3).
- [ ] Competitors on the source worker with Case 03 helpers (section 3.3).
- [ ] Snapshot taken; Predictive settings verified (section 4).
- [ ] Results sheet prepared with VM names, workers and planned load.

<a id="session"></a>

## 0. Session values

*Run these commands in the administrator terminal.*

```sh
export DS_NS=openshift-kube-descheduler-operator
export PC=load-leveling-evictable
export THRESHOLD=-999999999
# Replace with the approved values:
export MOVABLE_NS='REPLACE_PROJECT' MOVABLE_VM='REPLACE_VM'
export TARGET='REPLACE_AGREED_DESTINATION_WORKER'
export LL_EVIDENCE="$HOME/load-leveling-evidence-$(date +%Y%m%d-%H%M%S)"   # private, never in Git
mkdir -p "$LL_EVIDENCE"
case "$MOVABLE_NS/$MOVABLE_VM/$TARGET" in
  *REPLACE*|virt-scheduling-lab/*|*/placement-01/*) echo "STOP: set the Case 07 movable VM, not a placeholder or a Case 01 VM" ;;
  *) echo "values set" ;;
esac
```

**Expected result:** `values set`. `SOURCE` is set in section 3.2, from where
the movable VM actually runs. Keep this terminal open; later sections reuse its
variables.

<a id="approvals"></a>

## 1. Approvals first

Record each approval with name and time on the results sheet. Without all of
them, the test is **Blocked**.

- **Descheduler owner:** five spec fields change for the window and are then
  restored. Agree on the change window with anyone else who manages the
  object (section 4.1). Confirm which profile is active even if the mode
  already shows Predictive.
- **Cluster owner, soft taints:** `devEnableSoftTainter` adds soft scheduling
  hints to nodes it sees as busy. They affect scheduling of **every new pod in
  the cluster**, not only the test. Namespace and priority cannot limit this.
  The owner accepts this for the window, or the test stops here.
- **Cluster owner, VM hosts:** the test needs at least **two eligible VM
  hosts**. A host that is both worker and control plane can qualify only if the
  cluster owner agrees and the PSI and health proof in section 2.2 passes.
- **VM owner:** the movable VM is stopped, changed and started once before the
  test (restart), and changed back afterwards (second restart).
- **Load:** the competitor VMs, load type and duration are fixed in advance.
  No extra load is added during the session.
- **Destination:** the scheduler may pick **any** eligible worker, not only the
  agreed `TARGET`. Record where the VM actually lands.

<a id="preflight"></a>

## 2. Read-only preflight

Everything in this section only reads.

### 2.1 Versions, operators and schema

**Web console:** **Administration → Cluster Settings** shows the version.
**Ecosystem → Installed Operators** (older consoles: **Operators → Installed
Operators**) shows OpenShift Virtualization and Kube Descheduler Operator as
**Succeeded**. Choose project `openshift-kube-descheduler-operator` to find the
descheduler operator.

![Installed Operators with the Kube Descheduler Operator (navigation example only)](images/01-operator.png)

<details>
<summary>Equivalent CLI</summary>

~~~sh
oc get clusterversion version -o jsonpath='{.status.desired.version}{"\n"}'
oc get csv -n openshift-cnv
oc get csv -n "$DS_NS"
oc get hco -n openshift-cnv kubevirt-hyperconverged \
  -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
S='.spec.versions[] | select(.name=="v1").schema.openAPIV3Schema.properties.spec.properties'
oc get crd kubedeschedulers.operator.openshift.io -o json | jq -r "$S.profiles.items.enum[]"
oc get crd kubedeschedulers.operator.openshift.io -o json \
  | jq "$S.profileCustomizations.properties | {devActualUtilizationProfile, devDeviationThresholds, devEnableSoftTainter, thresholdPriority}"
for f in mode deschedulingIntervalSeconds evictionLimits profileCustomizations.thresholdPriority \
         profileCustomizations.devActualUtilizationProfile profileCustomizations.devDeviationThresholds \
         profileCustomizations.devEnableSoftTainter; do
  oc explain "kubedescheduler.spec.$f" --api-version=operator.openshift.io/v1 >/dev/null && echo "ok $f" || echo "MISSING $f"
done
~~~

</details>

**Expected result:** both CSVs `Succeeded`; HCO `Available=True`,
`Degraded=False`, `Progressing=False`; the profile list contains
`KubeVirtRelieveAndMigrate`; each `dev*` field and `thresholdPriority` exists,
and where the schema lists allowed values they include `PrometheusCPUCombined`
and `AsymmetricLow`; every line says `ok`. A missing field is a **stop**: do
not use another profile, an older fallback, or an unknown field. The schema
check has no console equivalent; the CLI above is read-only.

### 2.2 Pressure (PSI) on the VM hosts: three separate checks

The profile requires pressure stall information (PSI) on **all worker
nodes**. Record the host, monitoring, and operator checks separately.
Use [host setup](PLATFORM-SETUP.md#c-psi) when the kernel has PSI disabled.

| Layer | Question | Where to look |
| --- | --- | --- |
| A. Host runtime | Does each worker expose CPU pressure? | Applied MachineConfig and the host's `/proc/pressure/cpu` |
| B. Metric visibility | Does monitoring show CPU pressure samples for every worker? | Metrics query |
| C. Operator admission | Does the descheduler operator accept the settings? | The operator's own runtime view, then the KubeDescheduler conditions (section 4.4) |

Record all three checks. If monitoring shows samples but the operator cannot
read pressure, stop and hand the results to the platform owner.

**A. Configuration.** Console: **Compute → Nodes →** a worker → **YAML** shows
the `machineconfiguration.openshift.io/currentConfig` annotation; **Compute →
MachineConfigs →** that config shows its kernel arguments.

<details>
<summary>Equivalent CLI (read-only)</summary>

~~~sh
oc get nodes -l node-role.kubernetes.io/worker -o name | tee "$LL_EVIDENCE/workers.txt"
oc get nodes -l node-role.kubernetes.io/worker,node-role.kubernetes.io/control-plane -o name
oc get nodes -l node-role.kubernetes.io/worker,node-role.kubernetes.io/master -o name
for n in $(oc get nodes -l node-role.kubernetes.io/worker -o jsonpath='{.items[*].metadata.name}'); do
  mc=$(oc get node "$n" -o jsonpath='{.metadata.annotations.machineconfiguration\.openshift\.io/currentConfig}')
  printf '%s %s %s\n' "$n" "$mc" "$(oc get mc "$mc" -o jsonpath='{.spec.kernelArguments}')"
done | tee "$LL_EVIDENCE/psi-kernel-args.txt"
~~~

</details>

Verify that the kernel exposes CPU pressure on each worker. If authorized,
repeat this command for each worker listed above. Replace `REPLACE_WORKER`
with its name. The command uses a temporary node debug pod.

~~~sh
NODE=REPLACE_WORKER
oc debug "node/$NODE" -- chroot /host cat /proc/pressure/cpu
~~~

**Expected result:** each host returns pressure lines. All-zero readings
are valid on an idle host. Use `psi=1` in
[host setup](PLATFORM-SETUP.md#c-psi) if the file is missing. The two role
queries above identify dual-role hosts. Check PSI on those workers too,
and get owner approval before using one as a migration host.

**B. Metric visibility.** Open **Observe → Metrics** and run the query below.

```promql
count by (node) (container_pressure_cpu_waiting_seconds_total{job="kubelet",metrics_path="/metrics/cadvisor",id="/"})
```

<details>
<summary>Equivalent CLI (read-only)</summary>

~~~sh
oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus -- \
  promtool query instant http://localhost:9090 'count by (node) (container_pressure_cpu_waiting_seconds_total{job="kubelet",metrics_path="/metrics/cadvisor",id="/"})' \
  | tee "$LL_EVIDENCE/psi-metric-visibility.txt"
~~~

</details>

**Expected result:** one series for every worker. If a worker is missing,
check its metrics collection before continuing. Monitoring can return a
series with a zero rate even when the host pressure file is missing.
Use the host and operator checks to confirm PSI.

**C. Operator admission.** The operator checks for the `/proc/pressure`
directory in its own container. This read-only check looks at the same place.
There is no console equivalent; the condition itself is read in section 4.4.

<details>
<summary>CLI: operator runtime pressure view (read-only)</summary>

~~~sh
oc exec -n "$DS_NS" deploy/descheduler-operator -- ls -ld /proc/pressure
oc exec -n "$DS_NS" deploy/descheduler-operator -- cat /proc/pressure/cpu
~~~

</details>

**Expected result:** pressure lines such as
`some avg10=… avg60=… avg300=… total=…`. If the file is missing,
check the host where the operator pod runs. If PSI is off there, include
that host's pool in the approved [rollout](PLATFORM-SETUP.md#c-psi).
If the host file exists and the operator still cannot read it, stop and
give both readings to the platform owner. Verify the operator conditions
in section 4.4 after applying the Predictive configuration.

### 2.3 Nodes, storage and migration settings

**Web console:** **Compute → Nodes**: workers show **Ready**.

![Compute → Nodes list showing node readiness (navigation example only)](images/02-node-readiness.png)

<details>
<summary>Equivalent CLI</summary>

~~~sh
oc get nodes -l node-role.kubernetes.io/worker -L kubevirt.io/schedulable
oc get nodes -l node-role.kubernetes.io/worker -o custom-columns=NAME:.metadata.name,TAINTS:.spec.taints
oc get kubevirt -n openshift-cnv -o jsonpath='{.items[0].spec.configuration.migrations}{"\n"}{.items[0].spec.configuration.evictionStrategy}{"\n"}'
oc get vmim -A
~~~

</details>

**Expected result:** at least two Ready, schedulable VM hosts with headroom for
the movable VM; migration limits not explicitly `0`; record the cluster default
eviction strategy; no migration in progress anywhere. Record existing
`PreferNoSchedule` taints in section 4.2.

### 2.4 Isolation check (repeat before Automatic)

`LowNodeUtilization` ignores namespaces, so **priority is the boundary**. Run
this block now, and again in section 6. It joins all pods and all priority
classes, so it has no console equivalent; use the CLI.

<details>
<summary>CLI: isolation check (read-only)</summary>

~~~sh
oc get pods -A -o json > "$LL_EVIDENCE/pods-all.json" && echo "pod list complete" || echo "INCOMPLETE - stop"
jq -r --arg ns "$MOVABLE_NS" --arg vm "$MOVABLE_VM" --arg pc "$PC" --argjson t "$THRESHOLD" '
  .items[]
  | ((.metadata.namespace == $ns) and ((.metadata.labels // {})["vm.kubevirt.io/name"] == $vm)) as $movable
  | ((.metadata.annotations // {}) | has("descheduler.alpha.kubernetes.io/evict")) as $force
  | select( $force
            or ($movable and (.spec.priority != -1000000000 or .spec.priorityClassName != $pc))
            or ((($movable) | not) and (.spec.priority == null or .spec.priority < $t or .spec.priorityClassName == $pc)) )
  | "\(.metadata.namespace)/\(.metadata.name) priority=\(.spec.priority) class=\(.spec.priorityClassName // "-") force=\($force)"
' "$LL_EVIDENCE/pods-all.json" | tee "$LL_EVIDENCE/isolation-violations.txt"
oc get priorityclass -o json | jq -r --arg pc "$PC" --argjson t "$THRESHOLD" '
  .items[] | select((.value < $t and .metadata.name != $pc) or (.globalDefault == true and .value < $t))
  | "FOREIGN LOW CLASS \(.metadata.name) value=\(.value) globalDefault=\(.globalDefault)"'
~~~

</details>

**Expected result:** `pod list complete`; both outputs **empty**. Before
section 3.2 the movable VM is stopped, so it has no pod; that is fine. A missing
priority is not zero: it is a stop. Any other class below the threshold (for
example a class left by Case 01) is a stop, even if unused, because it clashes
with this test's isolation threshold. Report it to the cluster owner, who
decides what to do; do not edit the threshold or the guards. The owner agrees
that no new pod outside the test uses `$PC` or the force-evict annotation
during the window. Never add the force-evict annotation to the movable VM: it
bypasses this guard.

### 2.5 Permissions

No console equivalent; the checks are read-only.

<details>
<summary>CLI: permission checks</summary>

~~~sh
oc auth can-i list pods -A
oc auth can-i create priorityclasses.scheduling.k8s.io
oc auth can-i patch kubedeschedulers.operator.openshift.io -n "$DS_NS"
oc auth can-i get pods --subresource=log -n "$DS_NS"
oc auth can-i create pods --subresource=exec -n "$DS_NS"
oc auth can-i patch virtualmachines.kubevirt.io -n "$MOVABLE_NS"
oc auth can-i create pods --subresource=exec -n openshift-monitoring
~~~

</details>

**Expected result:** `yes` for all. Confirm that the administrator can use
**Start** and **Stop** for the test VMs. Confirm that each participant can
open **Console → Serial console** on the VMs they will use. These VM actions
and console access have their own permissions.

<a id="vms"></a>

## 3. Choose and prepare the VMs

*Administrator only; section 3.2 changes the cluster.*

### 3.1 Movable VM checklist (all must be yes)

Console: **Virtualization → VirtualMachines →** *Virtual machines* tab →
project → the VM → **Overview** (and **Console → Serial console**).

| Check | How |
| --- | --- |
| Owner accepts two restarts and the test window | Written |
| Linux guest with a working serial console | VM **Console → Serial console** |
| Disks are RWX and the VM is live-migratable | VMI condition `LiveMigratable=True` when running |
| Effective eviction strategy `LiveMigrate` (VM field, else cluster default from 2.3) | `oc get vm "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.spec.template.spec.evictionStrategy}'` |
| Reused VM is Running with run strategy `Always` | VM **Overview** and `oc get vm "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.spec.runStrategy}'` |
| No `priorityClassName` today | `oc get vm "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.spec.template.spec.priorityClassName}'` prints nothing |
| Placement rules allow at least one other worker | Read `spec.template.spec.affinity` and `nodeSelector`; they must not pin one node |
| Small, non-critical, disposable | Owner confirms |

**Do not reuse Case 03 fixtures unchanged as the movable VM.** Those VMs are
hard-pinned to one labelled worker and cannot move. They work well as
**competitors**. Case 01's `placement-01` and project `virt-scheduling-lab`
must not be used either.

If no existing VM passes, create a small new Linux VM in an approved project
(console **Virtualization → Catalog**), disk on **vxflexos / Block /
ReadWriteMany**, and treat it as the movable VM. Check its storage as in
[Case 01 storage preflight](../01-scheduling-and-migration/ADMIN-GUIDE.md#13-shared-block-storage).

### 3.2 Configure while stopped, then start

The priority class cannot be set on a running pod. It is set in the VM
template while the VM is **Stopped**, and the restart happens **before** any
observation.

1. Create the reserved class (must be new). Console: **Home → Search →**
   `PriorityClass` to confirm it is absent; creation is by the CLI file below
   (the file keeps the exact value and policy).

   <details>
   <summary>CLI: create the reserved class</summary>

   ~~~sh
   oc get priorityclass "$PC"        # Expected: NotFound
   oc create -f priorityclass/load-leveling-evictable.yaml
   oc get priorityclass "$PC" -o jsonpath='{.metadata.uid}{"\n"}' | tee "$LL_EVIDENCE/priorityclass-uid.txt"
   ~~~

   </details>

2. Record whether this is a reused VM or a new test VM on the sheet. For a
   reused VM, confirm it is Running with run strategy `Always`.
   Stop the VM (console: VM **Actions → Control → Stop**) and wait for
   **Stopped**. Then save its definition.

   <details>
   <summary>Equivalent CLI: stop, verify and save the definition</summary>

   Run the first command, then wait until the VMI is gone. Save the VM definition
   once the second command returns `NotFound`.

   ~~~sh
   virtctl stop "$MOVABLE_VM" -n "$MOVABLE_NS"
   oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS"     # Expected: NotFound
   ~~~

   Once it returns `NotFound`, save the definition:

   ~~~sh
   oc get vm "$MOVABLE_VM" -n "$MOVABLE_NS" -o json > "$LL_EVIDENCE/movable-vm-before.json"
   ~~~

   </details>

3. Add only the class, guarded by the saved version. Server dry-run first.

   <details>
   <summary>CLI: build and dry-run the VM patch</summary>

   ~~~sh
   RV=$(jq -r .metadata.resourceVersion "$LL_EVIDENCE/movable-vm-before.json")
   jq -n --arg rv "$RV" --arg pc "$PC" '[
     {op:"test", path:"/metadata/resourceVersion", value:$rv},
     {op:"add",  path:"/spec/template/spec/priorityClassName", value:$pc}]' > "$LL_EVIDENCE/vm-pc.patch.json"
   oc patch vm "$MOVABLE_VM" -n "$MOVABLE_NS" --type=json --patch-file="$LL_EVIDENCE/vm-pc.patch.json" \
     --dry-run=server -o jsonpath='{.spec.template.spec.priorityClassName}{"\n"}'
   ~~~

   </details>

   <details>
   <summary>CLI: apply after the dry run returns the reserved class name</summary>

   ~~~sh
   oc patch vm "$MOVABLE_VM" -n "$MOVABLE_NS" --type=json --patch-file="$LL_EVIDENCE/vm-pc.patch.json"
   ~~~

   </details>

   Console check: open VM **YAML** and verify
   `spec.template.spec.priorityClassName: load-leveling-evictable`. Use the
   patch above to set the field against the saved version.

4. Start the VM (**Actions → Control → Start**) and wait for the guest to boot.

   <details>
   <summary>Equivalent CLI: start the VM</summary>

   ~~~sh
   virtctl start "$MOVABLE_VM" -n "$MOVABLE_NS"
   ~~~

   </details>
5. Record the source worker and check the pod. Console: VM **Overview → Node**.

   <details>
   <summary>CLI: record SOURCE and check the pod (read-only)</summary>

   ~~~sh
   export SOURCE=$(oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.status.nodeName}')
   echo "SOURCE=$SOURCE TARGET=$TARGET"
   oc get pods -n "$MOVABLE_NS" -l vm.kubevirt.io/name="$MOVABLE_VM" \
     -o custom-columns=NAME:.metadata.name,PRIORITY:.spec.priority,CLASS:.spec.priorityClassName,NODE:.spec.nodeName
   oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{range .status.conditions[*]}{.type}={.status} {end}{"\n"}'
   ~~~

   </details>

   **Expected result:** `SOURCE` is set and differs from `TARGET`; priority
   `-1000000000`, class `load-leveling-evictable`; `Ready=True`,
   `LiveMigratable=True`. If the VM started on `TARGET`, agree a different
   `TARGET` with the owner. Do not steer it with new placement rules.

### 3.3 Competitors on the source worker

Competitors are other VMs **Running on `SOURCE`** that the owner allows to be
loaded. They must keep their normal priority (not `$PC`) and have no
force-evict annotation; section 2.4 checks this.

- **Existing VMs (preferred):** console **Virtualization → VirtualMachines**
  and read the **Node** column. CLI (read-only):
  `oc get vmi -A -o wide | awk -v n="$SOURCE" '$0 ~ n'`.
- **Case 03 fixtures:** prepare them on `SOURCE` using
  [Case 03 Path B](../03-cpu-memory-oversubscription/ADMIN-GUIDE.md#isolate)
  (label exactly `SOURCE`). Their hard pinning is fine for competitors.

Tools: copy the helpers from
[Case 03 guest-tools](../03-cpu-memory-oversubscription/guest-tools/) as
described in [Case 03, 3.3](../03-cpu-memory-oversubscription/ADMIN-GUIDE.md#path-a).
`stress-ng` is needed in competitors; `sysbench` in the movable VM only if the
optional baseline is used.

Plan the load in advance and write it on the sheet: which competitors run
`poc-load start cpu 900`, and optionally one **other** competitor running
`poc-load start mem 900 20` (one load per guest). The memory load rewrites
memory and also keeps one vCPU busy, so it adds CPU too. It is **not** a
memory-based policy test and not host memory overcommit. There is no fixed
amount of load that is known to trigger a move.

<a id="predictive"></a>

## 4. Snapshot and Predictive settings

### 4.1 Owner and other writers (read-only)

Console: **Ecosystem → Installed Operators** (older consoles **Operators →
Installed Operators**) → project `openshift-kube-descheduler-operator` → **Kube
Descheduler Operator** → **Kube Descheduler** tab → **cluster** → **YAML**.
Managed fields are hidden by default; use the CLI to see who writes the object.

<details>
<summary>Equivalent CLI</summary>

~~~sh
oc get kubedescheduler cluster -n "$DS_NS" --show-managed-fields \
  -o jsonpath='{range .metadata.managedFields[*]}{.manager}{" "}{.operation}{" "}{.time}{"\n"}{end}'
~~~

</details>

**Expected result:** you know who writes the object. If another tool or team
reconciles it, agree on a window before 4.3.

### 4.2 Snapshot (read-only)

Console: **Kube Descheduler** tab → **cluster** → **Details** (mode and
profiles) or **YAML**. In YAML use **Download** and keep the file private.

![Kube Descheduler tab with the cluster resource (navigation example only)](images/03-descheduler-resource.png)

<details>
<summary>Equivalent CLI</summary>

~~~sh
F='.spec | {mode, deschedulingIntervalSeconds, profiles, profileCustomizations, evictionLimits}'
oc get kubedescheduler cluster -n "$DS_NS" -o json > "$LL_EVIDENCE/kubedescheduler-snapshot.json"
jq "$F" "$LL_EVIDENCE/kubedescheduler-snapshot.json"
jq '.spec | keys' "$LL_EVIDENCE/kubedescheduler-snapshot.json"     # shows which fields were absent
RV0=$(jq -r .metadata.resourceVersion "$LL_EVIDENCE/kubedescheduler-snapshot.json")
oc get nodes -o json | jq -r '.items[] | .metadata.name as $n | (.spec.taints // [])[]
  | select(.effect=="PreferNoSchedule") | "\($n) \(.key)=\(.value // "") \(.effect)"' \
  | sort > "$LL_EVIDENCE/soft-taints-before.txt"
~~~

</details>

**Expected result:** a saved snapshot of the existing settings and a list
of existing soft taints. If the object is **NotFound**, follow
[descheduler setup](PLATFORM-SETUP.md#b-kubedescheduler), then take a snapshot.

### 4.3 Apply Predictive settings

*Administrator only: changes the shared descheduler.* Complete 4.1 and 4.2 first.

Open **Ecosystem → Installed Operators → Kube Descheduler Operator → Kube
Descheduler → cluster → YAML** to see the current settings. Use the guarded
patch to set the test values. Run the dry run and compare the output with the
values below before applying.

<details>
<summary>CLI: build and dry-run the guarded patch</summary>

~~~sh
jq --arg rv "$RV0" '.[0].value = $rv' descheduler/07a-predictive.patch.json > "$LL_EVIDENCE/07a.json"
oc patch kubedescheduler cluster -n "$DS_NS" --type=json --patch-file="$LL_EVIDENCE/07a.json" \
  --dry-run=server -o json | jq "$F"
~~~

</details>

<details>
<summary>CLI: apply and verify after the dry run matches</summary>

~~~sh
oc patch kubedescheduler cluster -n "$DS_NS" --type=json --patch-file="$LL_EVIDENCE/07a.json"
jq '[.[] | select(.op=="add") | {key: (.path | ltrimstr("/spec/")), value: .value}] | from_entries' \
  descheduler/07a-predictive.patch.json > "$LL_EVIDENCE/expected-fields.json"
diff <(jq -S . "$LL_EVIDENCE/expected-fields.json") \
     <(oc get kubedescheduler cluster -n "$DS_NS" -o json | jq -S "$F")   # expect no output
~~~

</details>

The dry run must show exactly the five values, with nothing removed. If the
`test` fails, someone changed the object: stop, find out who, take a fresh
snapshot. If the final `diff` shows extra server-added values, stop: 07b's
guards would not match and must not be edited.

Expected values in the **YAML** view after the guarded patch:

```yaml
spec:
  mode: Predictive
  deschedulingIntervalSeconds: 30
  profiles: [KubeVirtRelieveAndMigrate]
  profileCustomizations:
    devActualUtilizationProfile: PrometheusCPUCombined
    devDeviationThresholds: AsymmetricLow
    devEnableSoftTainter: true
    thresholdPriority: -999999999
  evictionLimits: {node: 1, total: 1}
```

### 4.4 Verify what the operator generated (read-only)

Console: **Kube Descheduler → cluster → Details** (and **YAML → status
conditions**); **Workloads → Deployments** or **Pods** in
`openshift-kube-descheduler-operator`, to see a new `descheduler-…` pod Ready.

![Kube Descheduler Details page (navigation example only)](images/04-descheduler-details.png)

<details>
<summary>Equivalent CLI</summary>

~~~sh
oc get kubedescheduler cluster -n "$DS_NS" -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason} {.message}{"\n"}{end}'
oc get hco -n openshift-cnv kubevirt-hyperconverged \
  -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
oc rollout status deploy/descheduler -n "$DS_NS" --timeout=180s
oc get deploy descheduler -n "$DS_NS" -o jsonpath='{.spec.template.spec.containers[0].args}{"\n"}' | tee "$LL_EVIDENCE/args-predictive.txt"
oc get configmap cluster -n "$DS_NS" -o jsonpath='{.data.policy\.yaml}' > "$LL_EVIDENCE/policy-predictive.yaml"
grep -c 'name: DefaultEvictor' "$LL_EVIDENCE/policy-predictive.yaml"
grep -c 'priorityThreshold' "$LL_EVIDENCE/policy-predictive.yaml"
grep -n -E 'LowNodeUtilization|Deviation|thresholds|targetThresholds|prometheus|query|maxNoOfPodsToEvict|-999999999' "$LL_EVIDENCE/policy-predictive.yaml"
oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus -- \
  promtool query instant http://localhost:9090 kubevirt_hco_misconfigured_descheduler
~~~

</details>

**Expected result, stop if any fails.** Read the **conditions** to tell the
layers apart: a configuration problem, missing metric samples, and operator
refusal each show up differently.

- no `Degraded=True`; no PSI error message (that message means layer C in
  section 2.2 failed); HCO `Available=True`, `Degraded=False`,
  `Progressing=False`; rollout complete;
- args contain `--dry-run=true` and `--descheduling-interval=30s`, and the
  `EvictionsInBackground=true` feature gate;
- the `priorityThreshold` count equals the `DefaultEvictor` count, value
  `-999999999`;
- `LowNodeUtilization` present with deviation thresholds and a Prometheus
  query; limits 1 per node and 1 total. Copy the threshold values and the
  query text onto the sheet;
- HCO metric `0`. After the rollout, repeat the query after the next
  monitoring scrape if the first sample still shows `1`. Continue only
  when it reads `0`.

Record the metric per node with the query copied from the policy (read-only;
console: **Observe → Metrics**):

<details>
<summary>CLI: node metric before load</summary>

~~~sh
Q='PASTE_THE_QUERY_FROM_policy-predictive.yaml'
oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus -- \
  promtool query instant http://localhost:9090 "$Q" | tee "$LL_EVIDENCE/metric-before-load.txt"
~~~

</details>

Soft taints may appear from now on, even in Predictive mode. Compare with the
snapshot (console: **Compute → Nodes → node → Details → Taints**):

<details>
<summary>CLI: compare soft taints</summary>

~~~sh
oc get nodes -o json | jq -r '.items[] | .metadata.name as $n | (.spec.taints // [])[]
  | select(.effect=="PreferNoSchedule") | "\($n) \(.key)=\(.value // "") \(.effect)"' \
  | sort | diff "$LL_EVIDENCE/soft-taints-before.txt" -
~~~

</details>

<a id="candidate"></a>

## 5. Predictive candidate check (walkthrough step 4, read-only)

Start when the competitors report `RUNNING` and two minutes have passed.
Watch for **up to 5 minutes**.

**Web console:** **Workloads → Pods**, project
`openshift-kube-descheduler-operator`, pod `descheduler-…` → **Logs**.

<details>
<summary>Equivalent CLI</summary>

~~~sh
oc logs deploy/descheduler -n "$DS_NS" --since=5m | tee "$LL_EVIDENCE/predictive-log.txt" \
  | grep -i -E 'evict|LowNodeUtilization|overutilized|underutilized'
grep -i 'evict' "$LL_EVIDENCE/predictive-log.txt" | grep -o -E 'pod="[^"]+"' | sort | uniq -c
oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus -- \
  promtool query instant http://localhost:9090 "$Q" | tee "$LL_EVIDENCE/metric-loaded.txt"
~~~

</details>

**Expected result:** continue to Automatic only if **all** hold:

- a recent dry-run eviction names the movable VM's current `virt-launcher-…`
  pod, under `LowNodeUtilization`, with `SOURCE` reported as over-utilized;
- **no other pod** is named as a candidate (log wording can vary by version;
  read the lines, not only the count);
- `TARGET` (or another eligible worker) is reported under-utilized;
- the VM is still on `SOURCE` and no migration exists for it (VM **Overview**,
  or **Virtualization → VirtualMachines → Overview → Compute migrations**).

No candidate within 5 minutes: run `poc-load stop` in the competitors, record
**Not demonstrated** with the metric values, and go to [restore](#restore). Do
not add load beyond the plan.

<a id="activate"></a>

## 6. Fresh isolation and Automatic (walkthrough step 5)

*Administrator only: this step makes the descheduler really evict. There is no
console shortcut; the Visual or YAML editor must not be used for it, because
the guarded patch is what checks the version and all five fields.*

Immediately before:

1. Repeat the whole **2.4** block. Both outputs must be empty.
2. Check the reserved class and the movable pod.

   <details>
   <summary>CLI: class, pod and destination checks (read-only)</summary>

   ~~~sh
   oc get priorityclass "$PC" -o json | jq -e '.value == -1000000000 and .globalDefault != true and .preemptionPolicy == "Never"'
   test "$(oc get priorityclass "$PC" -o jsonpath='{.metadata.uid}')" = "$(cat "$LL_EVIDENCE/priorityclass-uid.txt")" && echo "class identity ok"
   oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.status.nodeName}{" "}{range .status.conditions[*]}{.type}={.status} {end}{"\n"}'
   oc get node "$TARGET" -o jsonpath='{range .status.conditions[?(@.type=="Ready")]}{.status}{end} unschedulable={.spec.unschedulable}{"\n"}'
   oc get vmim -n "$MOVABLE_NS"
   ~~~

   </details>

   Also check the selected launcher pods belong to this running instance:

   <details>
   <summary>CLI: launcher pod ownership (read-only)</summary>

   ~~~sh
   VMI_UID=$(oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.metadata.uid}')
   oc get pods -n "$MOVABLE_NS" -l vm.kubevirt.io/name="$MOVABLE_VM" -o json \
     | jq -e --arg uid "$VMI_UID" '(.items | length) == 1 and
         all(.items[]; any(.metadata.ownerReferences[]?; .kind == "VirtualMachineInstance" and .uid == $uid))'
   ~~~

   </details>

   **Expected result:** `true`; `class identity ok`; ownership `true`; VM on
   `SOURCE` with `LiveMigratable=True`; `TARGET` `True` and not unschedulable;
   no running migration.
3. The Predictive candidate from section 5 is from the **last few minutes**
   and still names the movable VM only.

Before activating, open the VM **Overview** and the **Compute migrations**
list, or start the two corresponding CLI watches below in separate terminals.
Keep the [return patch](#back) ready. Then activate with a fresh version:

<details>
<summary>CLI: guarded activation</summary>

~~~sh
oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.metadata.uid}{"\n"}' > "$LL_EVIDENCE/vmi-before.uid"
oc get vmim -n "$MOVABLE_NS" -o json > "$LL_EVIDENCE/migrations-before.json"
RV1=$(oc get kubedescheduler cluster -n "$DS_NS" -o jsonpath='{.metadata.resourceVersion}')
jq --arg rv "$RV1" '.[0].value = $rv' descheduler/07b-automatic.patch.json > "$LL_EVIDENCE/07b.json"
date -u +%FT%TZ | tee "$LL_EVIDENCE/automatic-start.txt"
oc patch kubedescheduler cluster -n "$DS_NS" --type=json --patch-file="$LL_EVIDENCE/07b.json"
oc rollout status deploy/descheduler -n "$DS_NS" --timeout=180s
oc get deploy descheduler -n "$DS_NS" -o jsonpath='{.spec.template.spec.containers[0].args}{"\n"}'
oc get pods -n "$DS_NS" -o wide
~~~

</details>

07b applies only if the version and all five fields are exactly the test
values. If it fails, nothing changed; re-read and compare. Do not edit guards.
**Expected result:** args **without** `--dry-run=true`; a new, Ready descheduler
pod (**Workloads → Pods** in `openshift-kube-descheduler-operator`).

Keep watching the VM and migrations while the descheduler rolls out. Have a
second observer open the new descheduler pod's **Logs** as it becomes ready
and capture the eviction line. Return to **Predictive** as soon as a migration
appears, even if the observer is still collecting the log. Use one CLI watch
per terminal:

<details>
<summary>CLI: three watch terminals</summary>

~~~sh
# Terminal 1 - log of the CURRENT pod (returning to Predictive replaces it)
oc logs -f deploy/descheduler -n "$DS_NS" | tee "$LL_EVIDENCE/automatic-log.txt" \
  | grep --line-buffered -i -E 'evict|LowNodeUtilization'
# Terminal 2
oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o wide -w
# Terminal 3
oc get vmim -n "$MOVABLE_NS" -w
~~~

</details>

**Expected result:** the Automatic log records one eviction request. With
background evictions it can show `evictionRequests=1` and `evictedPods=0`
without listing the pod. The earlier Predictive log identifies that pod.
Look for a new cluster-created migration (normally named
`kubevirt-evacuation-…`) for the movable VM. In the console,
open **Virtualization → VirtualMachines → Overview**, find the **Compute
migrations** summary and click a status count to open the list. Fallback:
**Home → Search →** `VirtualMachineInstanceMigration` with the project selected.

![Compute migrations history with status and source and target columns](images/07-compute-migrations.png)

<a id="back"></a>

## 7. Back to Predictive

*Administrator only.* Use the CLI patch to return the mode to **Predictive**.
Check the mode in **Kube Descheduler → cluster → YAML**.

**As soon as the migration appears** (any phase), return to Predictive.
New evictions stop once the operator applies the change. Requests already
submitted and migrations in flight can still finish.

<details>
<summary>CLI: return to Predictive and verify rollout</summary>

~~~sh
oc patch kubedescheduler cluster -n "$DS_NS" --type=json --patch-file=descheduler/07c-back-to-predictive.patch.json
oc rollout status deploy/descheduler -n "$DS_NS" --timeout=180s
oc get deploy descheduler -n "$DS_NS" -o jsonpath='{.spec.template.spec.containers[0].args}{"\n"}'   # --dry-run=true again
~~~

</details>

**Expected result:** rollout complete and `--dry-run=true` in the args again.

**Timeout or anything unexpected** (no migration 5 minutes after the new pod
is Ready, another pod named, a failed migration): apply 07c at once, stop the
load, record **Not demonstrated** or **Fail** with evidence. The interval is
not a deadline: cooldowns, filters and blockers can delay a move. No node
drain, pod delete, or manual migration presented as a result.

### 7.1 Proof (read-only)

Console: VM **Overview** shows the new **Node** and **Running**; the
**Compute migrations** list shows the migration as **Succeeded**. Wait
for the VM to be ready on the new node. To see its instance conditions in
the console, use **Home → Search → VirtualMachineInstance**, select the
test project and instance, and check the **YAML** tab under
`status.conditions`.

Before stopping the VM during cleanup, capture the **Succeeded** row and
the VM's **Overview**. Keep those captures private. The migration record
can disappear when the VM stops.

You can also check **Overview → View all events** from the cluster
overview. Select the test project and filter for `migration`. In the
rehearsal, the evacuation controller created the migration and the source
node reported success.

![OpenShift console events for creating and completing the automatic migration](images/11-automatic-migration-events.png)

<details>
<summary>Equivalent CLI</summary>

~~~sh
T0=$(cat "$LL_EVIDENCE/automatic-start.txt")
oc get vmim -n "$MOVABLE_NS" -o json | jq -r --arg vm "$MOVABLE_VM" --arg t "$T0" \
  --slurpfile before "$LL_EVIDENCE/migrations-before.json" '.items[]
  | .metadata.uid as $uid
  | select(.spec.vmiName == $vm and .metadata.creationTimestamp >= $t)
  | select(any($before[0].items[]; .metadata.uid == $uid) | not)
  | "\(.metadata.name) created=\(.metadata.creationTimestamp) phase=\(.status.phase)"' \
  | tee "$LL_EVIDENCE/migration-result.txt"
oc get events -n "$MOVABLE_NS" --field-selector reason=SuccessfulMigration
oc wait vmi/"$MOVABLE_VM" -n "$MOVABLE_NS" --for=condition=Ready --timeout=120s
oc wait vmi/"$MOVABLE_VM" -n "$MOVABLE_NS" --for=condition=LiveMigratable --timeout=120s
test "$(oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.metadata.uid}')" = "$(cat "$LL_EVIDENCE/vmi-before.uid")" \
  && echo "Running-instance ID unchanged" || echo "STOP: running instance changed"
oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.metadata.uid}{" node="}{.status.nodeName}{"\n"}{.status.migrationState.sourceNode}{" -> "}{.status.migrationState.targetNode}{" completed="}{.status.migrationState.completed}{" failed="}{.status.migrationState.failed}{"\n"}'
oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{range .status.conditions[*]}{.type}={.status} {end}{"\n"}'
~~~

</details>

**Pass** requires a Predictive log naming only the movable pod as a
`LowNodeUtilization` candidate, an Automatic log showing one eviction request,
and exactly one new cluster-created migration for the movable VM after `T0`.
The migration must reach `Succeeded` from `SOURCE` to a different node. The
instance UID and guest boot ID must match the baseline, guest uptime must
increase (walkthrough step 6), and the instance must return to `Ready=True`
and `LiveMigratable=True`. Record whether the destination was `TARGET` or
another worker. If the Automatic log is missing, record **Not demonstrated**.
The eviction limits apply each cycle.

While the planned load is still running, repeat the node-metric query:

<details>
<summary>CLI: node metric after the move</summary>

~~~sh
oc exec -n openshift-monitoring prometheus-k8s-0 -c prometheus -- \
  promtool query instant http://localhost:9090 "$Q" | tee "$LL_EVIDENCE/metric-after-move.txt"
~~~

</details>

Record whether the source/destination metric changed. Moving an idle VM may
make little difference to the source load. A successful migration proves the
automatic move; it does not by itself prove better workload performance.

<a id="restore"></a>

## 8. Restore

*Administrator only: changes the shared descheduler. Use the guarded patch;
do not paste YAML in the console.*

1. Loads stopped (walkthrough step 7); no migration in progress.
2. Mode is Predictive (section 7).
3. Decide the mode **before** restoring (the patch runs once; its guards fail
   on a second run):

   <details>
   <summary>CLI: choose the restore mode</summary>

   ~~~sh
   jq -r '.spec.mode // "absent"' "$LL_EVIDENCE/kubedescheduler-snapshot.json"
   RESTORE_MODE=true    # snapshot mode Predictive or absent
   # Snapshot mode Automatic: keep RESTORE_MODE=true only with the owner's explicit
   # approval, because it resumes the previous policy at once. Otherwise set:
   # RESTORE_MODE=false  (hand over in Predictive; the owner changes mode later)
   ~~~

   </details>

4. Restore only the touched fields, guarded:

   <details>
   <summary>CLI: guarded restore (review, dry-run, apply, verify)</summary>

   ~~~sh
   CUR_RV=$(oc get kubedescheduler cluster -n "$DS_NS" -o jsonpath='{.metadata.resourceVersion}')
   jq --arg rv "$CUR_RV" --argjson restore_mode "$RESTORE_MODE" -f descheduler/07d-restore-touched-fields.jq \
     "$LL_EVIDENCE/kubedescheduler-snapshot.json" > "$LL_EVIDENCE/restore.patch.json"
   cat "$LL_EVIDENCE/restore.patch.json"     # review
   oc patch kubedescheduler cluster -n "$DS_NS" --type=json --patch-file="$LL_EVIDENCE/restore.patch.json" --dry-run=server -o json | jq "$F"
   oc patch kubedescheduler cluster -n "$DS_NS" --type=json --patch-file="$LL_EVIDENCE/restore.patch.json"
   diff <(jq -S "$F | del(.mode)" "$LL_EVIDENCE/kubedescheduler-snapshot.json") \
        <(oc get kubedescheduler cluster -n "$DS_NS" -o json | jq -S "$F | del(.mode)")   # expect no output
   oc get kubedescheduler cluster -n "$DS_NS" -o jsonpath='mode={.spec.mode}{"\n"}'
   ~~~

   </details>

   A failed guard means someone else changed the object: nothing is written;
   stop and review with the owner. Never paste the old full YAML (it contains
   status and metadata) back over the object. **Expected result:** the mode is
   the snapshot value, or `Predictive` when `RESTORE_MODE=false`; the `diff` is
   empty.
5. Soft taints, after two intervals (console: **Compute → Nodes → node →
   Details → Taints**):

   <details>
   <summary>CLI: compare soft taints (read-only)</summary>

   ~~~sh
   oc get nodes -o json | jq -r '.items[] | .metadata.name as $n | (.spec.taints // [])[]
     | select(.effect=="PreferNoSchedule") | "\($n) \(.key)=\(.value // "") \(.effect)"' \
     | sort | diff "$LL_EVIDENCE/soft-taints-before.txt" -
   ~~~

   </details>

   **Expected result:** no difference. A test-added soft taint that remains
   goes to the cluster owner, who decides whether to remove it.
6. Confirm that the descheduler owner has the restored settings.

<a id="cleanup"></a>

## 9. Cleanup

*Administrator only.*

1. Stop the movable VM as in [section 3.2](#32-configure-while-stopped-then-start).
   Use **Actions → Control → Stop** or the equivalent CLI. After the VMI is
   gone, remove the added field against the current VM version:

   <details>
   <summary>CLI: guarded removal of the priority class from the VM</summary>

   ~~~sh
   RV=$(oc get vm "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.metadata.resourceVersion}')
   jq -n --arg rv "$RV" --arg pc "$PC" '[
     {op:"test",   path:"/metadata/resourceVersion", value:$rv},
     {op:"test",   path:"/spec/template/spec/priorityClassName", value:$pc},
     {op:"remove", path:"/spec/template/spec/priorityClassName"}]' > "$LL_EVIDENCE/vm-pc-remove.json"
   oc patch vm "$MOVABLE_VM" -n "$MOVABLE_NS" --type=json --patch-file="$LL_EVIDENCE/vm-pc-remove.json"
   ~~~

   </details>

   Use **Actions → Control → Start** or the same CLI to start a reused VM.
   Verify its original `Always` run strategy in VM **YAML** or with
   `oc get vm "$MOVABLE_VM" -n "$MOVABLE_NS" -o jsonpath='{.spec.runStrategy}'`.
   For a VM created for this test, agree with the owner before deleting the
   VM and its disks.
2. Competitors: `poc-load status` says `NOT running`. Remove copied helpers or
   Case 03 fixtures as described in [Case 03 cleanup](../03-cpu-memory-oversubscription/ADMIN-GUIDE.md#reset).
3. PriorityClass, only if no pod uses it and the UID matches:

   <details>
   <summary>CLI: guarded class removal</summary>

   ~~~sh
   oc get pods -A -o json | jq -r --arg pc "$PC" '.items[] | select(.spec.priorityClassName == $pc) | "\(.metadata.namespace)/\(.metadata.name)"'   # expect empty
   test "$(oc get priorityclass "$PC" -o jsonpath='{.metadata.uid}')" = "$(cat "$LL_EVIDENCE/priorityclass-uid.txt")" \
     && oc delete priorityclass "$PC" || echo "UID MISMATCH - not deleting"
   ~~~

   </details>

4. Keep `$LL_EVIDENCE` private; it contains names and UIDs.

## 10. Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| Operator Degraded, PSI message | Operator admission (layer C, section 2.2) failed: **Blocked**; review the three checks with the platform owner and follow [host setup](PLATFORM-SETUP.md#c-psi) |
| Metric samples visible but operator cannot read `/proc/pressure/cpu` | Layers B and C disagree: **Blocked**, platform owner review |
| Worker also listed as control plane | Owner review; can qualify only with owner agreement and passing PSI and health proof |
| HCO metric `1` or alert | Profile or customizations not accepted by this HCO release |
| FOREIGN LOW CLASS printed | Another priority class clashes with the isolation threshold: stop, cluster owner decides; do not edit guards |
| No candidate | Load too small relative to the cluster average, metric still settling, or eviction filters; record **Not demonstrated** |
| Another pod named | Isolation broken: 07c at once, stop |
| Launcher rejected: class not found | Section 3.2 step 1 skipped |
| `LiveMigratable=False` | Non-RWX disk or other blocker; choose another VM |
| Migration to another eligible worker | Scheduler choice; record the actual destination |
