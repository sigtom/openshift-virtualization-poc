# Walkthrough: load-aware automatic live migration

> The [rehearsal](#rehearsal-result) passed on OpenShift 4.22. This
> walkthrough targets OpenShift 4.21. Record your own values on the
> [results sheet](RESULTS-TEMPLATE.md).

**Goal:** add CPU load on one worker and see OpenShift live-migrate one
approved VM away from it by itself, without restarting the guest. If you know
VMware DRS, the idea is familiar. A policy check spots a busy host and can
start a live migration.

Terms for VMware admins:

| Here | Think of it as |
| --- | --- |
| **Worker** (node) | An ESXi host that runs VMs |
| **Descheduler** | A policy-driven placement review that runs on a timer, like a DRS check |
| **Live migration** | vMotion with the guest still running |
| **Movable VM** | The one VM allowed to move |
| **Competitor VMs** | VMs on the same worker that create the load |

The administrator prepares the test and manages the shared descheduler.
You start the agreed guest load and check what happens to the movable VM.
Start when the administrator confirms [platform setup](PLATFORM-SETUP.md)
and [test preparation](ADMIN-GUIDE.md#prepare) are complete.

A move is **not guaranteed**. The descheduler compares a combined CPU use and
CPU pressure value with the cluster average. If the loaded worker does not
stand out enough within 5 minutes, the result is **Not demonstrated**. That is
a valid outcome; do not add extra load.

![The movable VM and its three load generators share Worker A before the test](images/10-placement-before-load.png)

Every step gives the **web console** path first. The CLI is optional and
collapsed under *Equivalent CLI*.

## 1. Open the VMs

1. Open **Virtualization → VirtualMachines**, stay on the **Virtual machines**
   tab and select the project on your sheet.
2. Open the **movable VM**. On **Overview**, check that **Node** matches the
   source worker on your sheet and the status is **Running**.

   ![VM Overview showing the Node and status fields (navigation example only)](images/05-vm-overview.png)

3. Open **Console**, open the console-type dropdown (it shows **VNC console**)
   and choose **Serial console**. Click inside and press **Enter**. Log in with
   the account on your sheet.

   ![Serial console selected in the console dropdown (navigation example only)](images/06-serial-console.png)

4. Open each **competitor VM** in its own browser tab, with its serial console.
   Check that each one shows the **same Node** as the movable VM.
5. Optional graphs: **Compute → Nodes →** the source worker → **Overview**
   (CPU), and the same for the destination worker.

<details>
<summary>Equivalent CLI (read-only)</summary>

~~~sh
export MOVABLE_NS='PROJECT_FROM_SHEET' MOVABLE_VM='MOVABLE_VM_FROM_SHEET'
oc get vmi "$MOVABLE_VM" -n "$MOVABLE_NS" -o wide
oc get vmi -n "$MOVABLE_NS" -o wide
virtctl console "$MOVABLE_VM" -n "$MOVABLE_NS"     # press Ctrl+] to leave
~~~

</details>

If your sheet says the helpers are in `~/poc-bin`, run this **after every
login** in each guest (the tools come from
[Case 03](../03-cpu-memory-oversubscription/RUNBOOK.md)):

```sh
export PATH="$HOME/poc-bin:$PATH"
command -v poc-load poc-sysbench
```

**Expected result:** the VMs show **Running**, the consoles work, and the
movable VM and the competitors share one Node.

## 2. Record the movable VM's identity

In the **movable VM** serial console (guest commands, no console equivalent):

```sh
cat /proc/sys/kernel/random/boot_id
cut -d' ' -f1 /proc/uptime
date -u +%FT%TZ
```

Write all three on the sheet. The boot ID changes only if the guest restarts.

Optional baseline, only if your sheet lists it (1 thread, 30 s warm-up, 120 s
measured):

```sh
poc-sysbench cpu 30 120 1
```

**Expected result:** `Saved:` and a result. Record events per second. This is
only a before/after comparison; it is not needed to prove the move.

## 3. Start the competing load

Wait until the administrator says the **Predictive** settings are ready. Then,
in the serial console of **each competitor** your sheet lists for CPU load
(guest commands, no console equivalent):

```sh
poc-load start cpu 900
```

Optional, only in a **different** competitor if your sheet lists it:

```sh
poc-load start mem 900 20
```

The memory load also keeps one vCPU busy. It adds CPU too; it does not test a
memory-based rule.

After two minutes, in each competitor:

```sh
poc-load status
```

**Expected result:** `Started … load for 900s`, then `RUNNING`. The load stops
itself after 15 minutes. Run nothing in the movable VM during the load.

## 4. Watch the proposed move (Predictive)

In **Predictive** mode the descheduler logs proposed moves without evicting
pods, like DRS in manual mode that only recommends. The configured soft
scheduling hints can still affect new pods.

**Web console** (the administrator shows this, or you can read it): **Workloads
→ Pods**, choose project `openshift-kube-descheduler-operator`, open pod
`descheduler-…`, then the **Logs** tab.

<details>
<summary>Equivalent CLI (read-only)</summary>

~~~sh
oc logs deploy/descheduler -n openshift-kube-descheduler-operator --since=5m \
  | grep -i -E 'evict|LowNodeUtilization'
~~~

</details>

**Expected result:** within 5 minutes, a dry-run line names the movable VM's
`virt-launcher-…` pod, and no other pod. The movable VM's **Node** has not
changed.

If nothing appears after 5 minutes, go to step 7 and record **Not demonstrated**.

## 5. Let OpenShift move the VM (Automatic)

**Administrator:** repeats the safety checks and switches to **Automatic**
with the [guarded CLI steps](ADMIN-GUIDE.md#activate).

**You, read-only:** watch the movable VM's **Overview**: status shows
**Migrating**, then **Running** with a new **Node**.

To see the migration record, open **Virtualization → VirtualMachines →
Overview**. The **Compute migrations** summary shows status counts; click a
count to open the **Compute migrations** list, then look for the new migration
reaching **Succeeded**.

![Compute migrations history with the Status, Source and Target columns](images/07-compute-migrations.png)

This is a historical example. For this test, look for a new record created
after the administrator switched to **Automatic**.

Fallback if that page differs on your console version: **Home → Search**,
resource **VirtualMachineInstanceMigration**, with your project selected.

As soon as the migration appears, the administrator switches back to
**Predictive**. New evictions stop once the operator applies the change;
requests already submitted can still finish.

<details>
<summary>Equivalent CLI (read-only)</summary>

Replace the names from your sheet.

~~~sh
oc get vmi MOVABLE_VM -n PROJECT -o wide -w
oc get vmim -n PROJECT -w
~~~

</details>

**Expected result:** a new migration appears and reaches **Succeeded**. Do not
start a migration yourself; a manual move does not count.

## 6. Confirm the guest did not restart

The serial console reconnects after the move (press **Enter**). In the movable
VM, run the step 2 commands again.

**Expected result:** the **same** boot ID, and uptime larger by about the
elapsed time. The VM shows **Running** on a different Node (**Overview →
Node**). Give the instance time to return to **Ready** after the migration
shows **Succeeded**. Write the new Node and the migration name on the sheet.
Capture the **Succeeded** row and the VM's **Overview** while the VM is
running. The migration row can disappear after VM shutdown.
Compare the source and destination graphs (**Compute → Nodes → worker →
Overview**) while the planned load is still running. Record whether the load
changed. The automatic move is the result this test measures.

## 7. Stop the load and finish

In each competitor serial console:

```sh
poc-load stop
poc-load status
```

**Expected result:** `Stopped helper-started processes`, then `NOT running`.

Optional recovery, only if you ran the baseline: wait two minutes, then run
`poc-sysbench cpu 30 120 1` in the movable VM again and record the result.

Hand the sheet to the administrator, who restores the shared settings.

**Stop and tell the administrator** if any other VM moves, the movable VM
restarts (boot ID changed), a migration fails, or a console shows `BLOCKED` or
`FAILED`.

## Rehearsal result

On OpenShift 4.22, three 10-vCPU load generators and one movable VM started
on Worker A, with VM disks on shared NFS Filesystem/RWX volumes. When the
three guests ran the Case 03 CPU load helper, Worker A's combined CPU use and
pressure score rose from 0.21 to 0.64. The score is the value used by this
policy and combines both readings.

Predictive identified only the movable VM. Automatic issued one eviction
request, and the cluster created a live migration that succeeded on Worker B.
All three load generators stayed on Worker A. The migrated VM returned to
**Ready** and **LiveMigratable** with the same instance UID and guest boot ID,
and its guest uptime increased. The load was stopped and the original
descheduler settings and soft taints were verified after restoration.

The console events below show the evacuation controller creating the
migration and the source node reporting success. From the cluster
**Overview** page, select **View all events** and choose the test project
to see events from your run.

![Console events for the evacuation controller creating the migration and the source node reporting success](images/11-automatic-migration-events.png)
