# Separate VMs with an anti-affinity rule

This follow-up answers two questions a VMware administrator might ask about a
DRS-style “separate virtual machines” rule.

| Check | OpenShift 4.22 rehearsal result |
| --- | --- |
| Apply the rule to an already-running pair and have the descheduler move one VM | **Requirement unmet.** The rule reached both running VM instances. The existing launcher pods still lacked the rule, and the VMs stayed together. |
| Correct a violation with the rule already on a launcher | **Passed in a separate exercise.** A preparation restart put the rule on the disposable launchers. The descheduler then live-migrated one VM. Its boot ID and running-instance ID stayed the same, and its peer stayed put. |

Use two disposable VMs in `virt-scheduling-lab`, two eligible workers, and
shared storage that supports live migration. The lab used shared RWX storage.
Follow [Case 01 preparation](ADMIN-GUIDE.md#prepare) for prerequisites. Keep
the other case fixtures stopped. For each change, use the console or the
matching CLI. The screenshots show the test VMs and controls. Host names are
shown as Worker A and Worker B.

## A. Add the rule while both VMs are running

The requirement is for the edit alone to cause the descheduler to move one
VM automatically, with both guests staying up and no operator-initiated
migration.

### 1. Check the starting placement

Choose two disposable VMs whose placement allows both workers and whose
templates have no pod anti-affinity. If the earlier spread test left a rule on
the fixtures, save their original settings and clear that test rule while
they are stopped, or start with a fresh pair.

Save each fixture’s original settings before editing. In **VM → YAML**, give
both VM templates the label `scheduling-lab.example.com/affinity-group: blue`
under `spec.template.metadata.labels`. Use the same **preferred** worker for
both if needed for this exercise. Leave a second worker eligible for live
migration. Start both VMs with **Actions → Control → Start**.

In **Virtualization → VirtualMachines → Virtual machines**, select the lab
project. Verify both VMs show **Running** on the same **Node**. In **Configuration
→ Scheduling → Affinity rules**, check that neither VM has a pod anti-affinity
rule yet.

![Two disposable VMs running on the same worker before the rule edit](images/aa-01-running-before.png)

<details>
<summary>Equivalent CLI and evidence setup</summary>

Run from `test-cases/01-scheduling-and-migration`. Set the names and source to
the disposable VMs and preferred worker approved for the session.

~~~sh
export NS=virt-scheduling-lab DS_NS=openshift-kube-descheduler-operator
export MOVER=REPLACE_MOVER PEER=REPLACE_PEER SOURCE=REPLACE_PREFERRED_WORKER
export GROUP_KEY=scheduling-lab.example.com/affinity-group
export PC=virt-scheduling-lab-evictable
umask 077
export LAB_EVIDENCE="${LAB_EVIDENCE:?use the private Case 01 preparation folder}"
test -s "$LAB_EVIDENCE/priorityclass-uid.txt"
for vm in "$MOVER" "$PEER"; do
  oc get vm "$vm" -n "$NS" -o json > "$LAB_EVIDENCE/$vm-original.json"
done
~~~

For a pair still stopped, add the group label and the approved preference.
This example sets the test fixture's preferred node-affinity list. Check the
saved settings before using it. Use the read-only check below if the pair is
already prepared and running.

~~~sh
fixture=$(jq -nc --arg key "$GROUP_KEY" --arg source "$SOURCE" '{
  spec:{template:{metadata:{labels:{($key):"blue"}},spec:{affinity:{nodeAffinity:{
    preferredDuringSchedulingIgnoredDuringExecution:[{weight:100,preference:{
      matchExpressions:[{key:"kubernetes.io/hostname",operator:"In",values:[$source]}]}}]
  }}}}}}')
for vm in "$MOVER" "$PEER"; do
  oc patch vm "$vm" -n "$NS" --type=merge -p "$fixture"
  virtctl start "$vm" -n "$NS"
done
~~~

Use this read-only helper to find the one running launcher owned by the current
VM instance. Keep this terminal open for the rest of the exercise.

~~~sh
launcher() {
  local uid
  uid=$(oc get vmi "$1" -n "$NS" -o jsonpath='{.metadata.uid}') || return 1
  oc get pods -n "$NS" -l "kubevirt.io/domain=$1" --field-selector=status.phase=Running -o json |
    jq -e --arg uid "$uid" '[.items[] | select(any(.metadata.ownerReferences[]?;
      .kind=="VirtualMachineInstance" and .uid==$uid))] | select(length==1) | .[0]'
}

oc get vmi "$MOVER" "$PEER" -n "$NS" -o wide
for vm in "$MOVER" "$PEER"; do
  launcher "$vm" | jq -e --arg key "$GROUP_KEY" '
    .metadata.labels[$key]=="blue" and (.spec.affinity.podAntiAffinity==null)'
  launcher "$vm" | jq -r '.metadata.uid' > "$LAB_EVIDENCE/$vm-launcher-before-edit.txt"
done
oc get vmim -n "$NS"
oc get kubedescheduler cluster -n "$DS_NS" -o jsonpath='{.spec.mode}{"\n"}'
~~~

</details>

**Expected:** both launchers have the group label, neither has pod anti-affinity,
no migration is active, and the descheduler is in **Predictive**.

### 2. Add required anti-affinity to each VM

1. Open **Configuration → Scheduling → Affinity rules → Add affinity rule**.
2. Select **Workload (pod) Anti-Affinity** and **Required during scheduling**.
   Set **Topology key** to `kubernetes.io/hostname`.
3. Select **Add expression**. Enter key
   `scheduling-lab.example.com/affinity-group`, operator **In**, and value
   `blue`. Select **Add**, then **Save affinity rule → Apply rules**.
4. Repeat for the second VM. Leave both running.

![Required workload anti-affinity with the group selector](images/aa-02-rule-editor.png)

![Required workload anti-affinity added alongside the existing node rules](images/aa-07-rule-listed.png)

<details>
<summary>Equivalent CLI</summary>

Use this patch only after confirming neither VM has existing pod anti-affinity.
It leaves their node-affinity settings in place.

~~~sh
rule=$(jq -nc --arg key "$GROUP_KEY" '{
  spec:{template:{spec:{affinity:{podAntiAffinity:{
    requiredDuringSchedulingIgnoredDuringExecution:[
      {topologyKey:"kubernetes.io/hostname",labelSelector:{matchExpressions:[
        {key:$key,operator:"In",values:["blue"]}
      ]}}
    ]
  }}}}}}')
for vm in "$MOVER" "$PEER"; do
  oc patch vm "$vm" -n "$NS" --type=merge -p "$rule"
done
~~~

</details>

### 3. Check the rule in three places

| Object | Console path | What the lab showed |
| --- | --- | --- |
| VM template | **VM → YAML** at `spec.template.spec.affinity` | Required pod anti-affinity appeared. |
| Running VM instance | **Home → Search → VirtualMachineInstance → VM name → YAML** at `spec.affinity` | The rule appeared with LiveUpdate. |
| Current launcher | **VM → Overview → General → Pod → YAML** at `spec.affinity` | The existing launcher still had no pod anti-affinity. |

<details>
<summary>Equivalent CLI</summary>

~~~sh
for vm in "$MOVER" "$PEER"; do
  printf '\n%s\n' "$vm"
  oc get vm "$vm" -n "$NS" -o jsonpath='{.spec.template.spec.affinity.podAntiAffinity}{"\n"}'
  oc get vmi "$vm" -n "$NS" -o jsonpath='{.spec.affinity.podAntiAffinity}{"\n"}'
  launcher "$vm" | jq -c '{node:.spec.nodeName,podRule:.spec.affinity.podAntiAffinity}'
  launcher "$vm" | jq -r '.metadata.uid' | cmp "$LAB_EVIDENCE/$vm-launcher-before-edit.txt" -
done
oc get vmim -n "$NS"
~~~

</details>

**Observed on OpenShift 4.22:** both VMs stayed Running on the original worker,
with the same launcher pods. The descheduler checks anti-affinity on the
running launcher pods. With LiveUpdate, the VM instance receives the new rule
and a later migration can carry it onto the destination launcher. Automatic
mode acts on candidates the descheduler can already see. If both launchers
still lack the rule, record that the requirement was unmet and leave the
descheduler in Predictive. [KubeVirt live-update behavior](https://kubevirt.io/user-guide/compute/node_assignment/#live-update)

## B. Rehearse automatic correction of a visible violation

This exercise starts with the rule on the launchers. The lab restarted the
disposable VMs to prepare them. The later descheduler-triggered live migration
preserved the guest boot ID.

### 1. Prepare both launchers with the rule

In **VM → Actions → Control → Stop**, stop both disposable VMs. In **YAML**,
keep the required rule from Part A and remove the group label from both VM
templates. Set the mover’s `spec.template.spec.priorityClassName` to
`virt-scheduling-lab-evictable` and `evictionStrategy` to `LiveMigrate`.
Keep the peer at normal priority. Start both VMs again on the preferred
source worker. Use the [Case 01 administrator guide](ADMIN-GUIDE.md#prepare)
to check the reserved class and shared storage.

<details>
<summary>Equivalent CLI</summary>

~~~sh
for vm in "$MOVER" "$PEER"; do virtctl stop "$vm" -n "$NS"; done
for vm in "$MOVER" "$PEER"; do
  oc wait vmi/"$vm" -n "$NS" --for=delete --timeout=180s
done
without_group=$(jq -nc --arg key "$GROUP_KEY" '{spec:{template:{metadata:{labels:{($key):null}}}}}')
for vm in "$MOVER" "$PEER"; do
  oc patch vm "$vm" -n "$NS" --type=merge -p "$without_group"
done
oc patch vm "$MOVER" -n "$NS" --type=merge \
  -p '{"spec":{"template":{"spec":{"priorityClassName":"virt-scheduling-lab-evictable","evictionStrategy":"LiveMigrate"}}}}'
for vm in "$MOVER" "$PEER"; do
  virtctl start "$vm" -n "$NS"
  oc wait vm/"$vm" -n "$NS" --for=condition=Ready --timeout=180s
done
for vm in "$MOVER" "$PEER"; do
  launcher "$vm" | jq -c --arg key "$GROUP_KEY" '{node:.spec.nodeName,priority:.spec.priority,
    group:.metadata.labels[$key],rule:.spec.affinity.podAntiAffinity}'
  oc get vmi "$vm" -n "$NS" -o jsonpath='{.metadata.uid}{"\n"}' > "$LAB_EVIDENCE/$vm-before-auto.uid"
done
~~~

</details>

**Expected:** both are on the same worker, both current launcher pods carry
the rule, and neither launcher has the group label. Only the mover has
priority `-1000000000`. Before creating a violation, record the mover’s boot
ID and uptime in **VM → Console → Serial console** or with
`virtctl console "$MOVER" -n "$NS"`:

~~~sh
cat /proc/sys/kernel/random/boot_id
cut -d' ' -f1 /proc/uptime
~~~

### 2. Create the test conflict

The rehearsal saved the group label on the running peer’s VM template. That
label remained absent from its running launcher. For this disposable lab pair,
the administrator then added the one test label to the peer launcher’s
metadata to create the conflict. The mover’s launcher already carried the
required rule. Keep changes to application VM definitions on their VM objects.

**Console:** from the peer’s **Overview → General → Pod**, open
**Actions → Edit labels**. Add `scheduling-lab.example.com/affinity-group=blue`,
keep the existing labels, and save. Confirm that the label is on the peer pod
and the pair still shares the same Node.

![The test group label on the disposable peer launcher](images/aa-06-peer-label.png)

<details>
<summary>Equivalent CLI for the temporary fixture label</summary>

The helper checks that the pod belongs to the peer’s current VM instance.
The resource version protects the label change against a concurrent update.

~~~sh
peer_launcher=$(launcher "$PEER")
peer_pod=$(jq -r '.metadata.name' <<< "$peer_launcher")
peer_rv=$(jq -r '.metadata.resourceVersion' <<< "$peer_launcher")
oc label pod "$peer_pod" -n "$NS" --resource-version="$peer_rv" "$GROUP_KEY=blue"
launcher "$PEER" | jq -e --arg key "$GROUP_KEY" '.metadata.labels[$key]=="blue"'
launcher "$MOVER" | jq -c '.spec.affinity.podAntiAffinity'
~~~

</details>

### 3. Preview the move, then let OpenShift act

Follow the [administrator checkpoints for this exercise](ADMIN-GUIDE.md#running-anti-affinity-admin)
to put the descheduler in the scoped **Predictive** configuration.
Verify the generated policy includes the case namespace, the priority guard
on every default evictor, and `RemovePodsViolatingInterPodAntiAffinity`.
Refresh the [isolation checks](ADMIN-GUIDE.md#activate) before Automatic.
Only the mover’s launcher can have the reserved low priority, and no
launcher can have the force-evict annotation.

Open **Workloads → Pods**, select the descheduler operator project, then
open the descheduler pod’s **Logs**. Look for a dry-run eviction naming only
the mover and the inter-pod anti-affinity strategy.

![Predictive log showing the selected launcher and the anti-affinity check](images/aa-03-predictive.png)

<details>
<summary>Equivalent CLI for the Predictive check</summary>

~~~sh
oc logs deploy/descheduler -n "$DS_NS" --since=5m |
  grep 'Evicted pod in dry run mode'
oc get vmim -n "$NS"
~~~

</details>

If the mover is the sole candidate and the strategy matches, open the VM and
migration watches **before** applying the guarded
[Automatic patch](ADMIN-GUIDE.md#activate). The administrator uses the mover
here and the inter-pod anti-affinity strategy in that section’s checks. In
the console, use **Installed Operators → Kube Descheduler Operator → Kube
Descheduler → cluster → YAML** and the same five-field check before changing
only `spec.mode`. Capture the Automatic pod’s logs while watching for a
new migration. As soon as the migration appears, return to Predictive with
the [return patch or original mode field](ADMIN-GUIDE.md#activate). Return
to Predictive immediately if anything unexpected appears or if five minutes
pass without a migration.

**Console:** watch each VM’s **Overview → Node**. Open **Virtualization →
VirtualMachines → Overview → Compute migrations** and select a status count
to open the list. As a fallback, open **Home → Search →
VirtualMachineInstanceMigration** in the lab project.

<details>
<summary>Equivalent CLI watches</summary>

Run each watch in a separate terminal.

~~~sh
oc get vmi -n "$NS" -o wide -w
~~~

~~~sh
oc get vmim -n "$NS" -w
~~~

~~~sh
oc logs -f deploy/descheduler -n "$DS_NS"
~~~

After switching to Automatic, open the new operand’s log. A background
eviction may show an eviction request before the migration finishes.

</details>

### 4. Verify and restore

Check for a new **Succeeded** migration of the mover, a different Node for
the mover, and the same Node for the peer. Recheck the mover’s boot ID in the
serial console and compare the VM instance IDs against the files from step 1.

![The automatic migration succeeded, with source and target shown as Worker A and B](images/aa-05-migration.png)

![The two Running VMs are now on different workers](images/aa-04-separated.png)

~~~sh
oc get vmim -n "$NS"
oc get vmi "$MOVER" "$PEER" -n "$NS" -o wide
for vm in "$MOVER" "$PEER"; do
  oc get vmi "$vm" -n "$NS" -o jsonpath='{.metadata.uid}{"\n"}' |
    cmp "$LAB_EVIDENCE/$vm-before-auto.uid" -
done
~~~

The rehearsal recorded one background eviction request, one completed
migration, and unchanged VM instance IDs and mover boot ID. The mover’s
uptime increased. Record those checks in the [results sheet](RESULTS-TEMPLATE.md#running-vm-anti-affinity).

Use the [guarded restore](ADMIN-GUIDE.md#restore) to return the original
descheduler settings. Stop the two fixtures and restore their saved labels,
affinity, priority, eviction strategy and original start state. Use **VM →
YAML** for the fields you changed. Stopping the disposable peer removes the
temporary launcher label with its pod.

<details>
<summary>Equivalent CLI to restore the two VM fixtures</summary>

Verify the snapshots belong to this run and these disposable VMs. Restore
only the fields the exercise used.

~~~sh
for vm in "$MOVER" "$PEER"; do virtctl stop "$vm" -n "$NS"; done
for vm in "$MOVER" "$PEER"; do
  oc wait vmi/"$vm" -n "$NS" --for=delete --timeout=180s
  saved="$LAB_EVIDENCE/$vm-original.json"
  current=$(oc get vm "$vm" -n "$NS" -o json)
  patch=$(jq -ce --arg key "$GROUP_KEY" --slurpfile before "$saved" '
    select(.metadata.uid==$before[0].metadata.uid and .spec.runStrategy=="Halted")
    | .spec.template as $current
    | $before[0].spec as $original
    | [{op:"test",path:"/metadata/resourceVersion",value:.metadata.resourceVersion},
       {op:"test",path:"/spec/runStrategy",value:"Halted"},
       {op:"add",path:"/spec/template/metadata/labels",
        value:(($current.metadata.labels // {} | del(.[$key]))
           + ($original.template.metadata.labels // {} | with_entries(select(.key==$key))))}]
      + (["affinity","priorityClassName","evictionStrategy"] | map(. as $field
        | ("/spec/template/spec/" + $field) as $path
        | if $original.template.spec | has($field)
          then {op:"add",path:$path,value:$original.template.spec[$field]}
          elif $current.spec | has($field) then {op:"remove",path:$path}
          else empty end))
      + [{op:"replace",path:"/spec/runStrategy",value:$original.runStrategy}]
    ' <<< "$current") || break
  oc patch vm "$vm" -n "$NS" --type=json -p "$patch" || break
done
~~~

</details>
