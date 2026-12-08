# Walkthrough: load-aware automatic live migration

> **Documentation reviewed, not rehearsed.** There are no screenshots yet. Use
> the names on your [results sheet](RESULTS-TEMPLATE.md).

**Goal:** add CPU load on one worker and see OpenShift live-migrate one
approved VM away from it by itself, without restarting the guest.

A **node** (or worker) is a physical host. The **movable VM** is the one VM
allowed to move. **Competitor VMs** share its worker and create the load. The
administrator prepares everything first and changes the shared descheduler
settings; you watch and run guest commands.

A move is **not guaranteed**. The descheduler compares a combined CPU use and
CPU pressure value with the cluster average. If the loaded worker does not
stand out enough within 5 minutes, the result is **Not demonstrated**. That is
a valid outcome; do not add extra load.

## 1. Open the VMs

1. Open **Virtualization → VirtualMachines** and select the project on your sheet.
2. Open the **movable VM**. On **Overview**, check **Node** matches the source
   worker on your sheet.
3. Open **Console**, choose **Serial console** in the dropdown, click inside
   and press **Enter**. Log in with the account on your sheet.
4. Open each **competitor VM** in its own browser tab, with its serial console.
   Check that each one shows the **same Node** as the movable VM.
5. Optional graphs: **Compute → Nodes →** the source worker → **Overview**
   (CPU), and the same for the destination worker.

If your sheet says the helpers are in `~/poc-bin`, run this **after every
login** in each guest (the tools come from
[Case 03](../03-cpu-memory-oversubscription/RUNBOOK.md)):

```sh
export PATH="$HOME/poc-bin:$PATH"
command -v poc-load poc-sysbench
```

**Expected:** the VMs are Running, consoles work, and the movable VM and the
competitors share one Node.

## 2. Record the movable VM's identity

In the **movable VM** console:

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

**Expected:** `Saved:` and a result. Record events per second. This is only a
before/after comparison; it is not needed to prove the move.

## 3. Start the competing load

Wait until the administrator says the **Predictive** settings are ready. Then,
in **each competitor** your sheet lists for CPU load:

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

**Expected:** `Started … load for 900s`, then `RUNNING`. The load stops itself
after 15 minutes. Run nothing in the movable VM during the load.

## 4. Watch the proposed move (Predictive)

In **Predictive** mode the descheduler logs proposed moves without evicting
pods. The configured soft scheduling hints can still affect new pods. The
administrator shows the log: **Workloads → Pods**, project
`openshift-kube-descheduler-operator`, pod `descheduler-…` → **Logs**.

**Expected:** within 5 minutes, a dry-run line names the movable VM's
`virt-launcher-…` pod, and no other pod. The movable VM's **Node** has not
changed.

If nothing appears after 5 minutes, go to step 7 and record **Not demonstrated**.

## 5. Let OpenShift move the VM (Automatic)

The administrator repeats the safety checks and switches to **Automatic**.

Watch the movable VM's **Overview**: status shows **Migrating**, then
**Running** with a new **Node**. Also open **Virtualization → Overview →
Migrations** (or **Home → Search →** `VirtualMachineInstanceMigration`). A new
migration appears and reaches **Succeeded**.

As soon as the migration appears, the administrator switches back to
**Predictive**. New evictions stop once the operator applies the change;
requests already submitted can still finish.

Optional CLI, read-only (replace the names from your sheet):

```sh
oc get vmi MOVABLE_VM -n PROJECT -o wide -w
oc get vmim -n PROJECT -w
```

Do not start a migration yourself; a manual move does not count.

## 6. Confirm the guest did not restart

The serial console reconnects after the move. In the movable VM, run the step 2
commands again.

**Expected:** the **same** boot ID, and uptime larger by about the elapsed
time. The VM shows **Running** on a different Node. Write the new Node and the
migration name on the sheet. Compare the source and destination graphs while
the planned load is still running. Record whether the load changed; a successful
move alone does not prove that workload performance improved.

## 7. Stop the load and finish

In each competitor:

```sh
poc-load stop
poc-load status
```

**Expected:** `Stopped helper-started processes`, then `NOT running`.

Optional recovery, only if you ran the baseline: wait two minutes, then run
`poc-sysbench cpu 30 120 1` in the movable VM again and record the result.

Hand the sheet to the administrator, who restores the shared settings.

**Stop and tell the administrator** if any other VM moves, the movable VM
restarts (boot ID changed), a migration fails, or a console shows `BLOCKED` or
`FAILED`.
