# Host and VM metrics checklist (Cases 03, 04 and 05)

Use this checklist to collect **worker host** and **measured VM** data for
[Case 03](03-cpu-memory-oversubscription/RUNBOOK.md) (CPU and memory),
[Case 04](04-network-oversubscription/RUNBOOK.md) (network) and
[Case 05](05-storage-iops/RUNBOOK.md) (VM storage IOPS).

## Before you start

- Console path: **Observe → Metrics**, then **Refresh → 30 seconds**. For one VM,
  also open the VM's **Metrics** tab.
- Record the UTC start and end of **baseline**, **loaded**, and **recovery**
  windows. Keep workload duration, queries and rate windows consistent across
  comparable repeats. Save the queries and measurements on the results sheet.
- Required filters: the **one test node** (`NODE`, and its node-exporter scrape
  `INSTANCE` from `node_uname_info{nodename="NODE"}`) and the **one measured VM**
  (`NS` and `VM`, plus its exact interface or disk). Never average all hosts or
  add unrelated series.
- Record missing data as **N/A** with the reason when known. An idle VM disk
  can have zero IOPS with no latency sample.
- Apply the agreed limits and the case's stop and repeat rules. Record any
  migration, restart, eviction or node event during the measurement window.

## What to record

| Area | Host (the one test node) | VM (the one measured VM) | Unit | Exact query or source |
| --- | --- | --- | --- | --- |
| CPU | CPU busy; CPU pressure only where already enabled | Guest CPU busy, vCPU delay or steal, benchmark throughput and latency | CPU %; pressure and delay in seconds per second; operations/s and ms | Guest `top` and benchmark output. Case 03 [metrics queries](03-cpu-memory-oversubscription/ADMIN-GUIDE.md#9-metrics-console-route-and-queries): *Host CPU busy*, *Host CPU pressure*, *Guest vCPU delay* |
| Memory | Memory available headroom; host swap used and swap in/out | Guest memory available; guest swap | GiB or % available; swap GiB and pages/s; guest bytes | Same table: *Host memory used estimate*, *Pod allocation headroom*, *Host swap*, *Guest memory / swap* |
| Network | NIC RX and TX throughput, packet drops and errors for the agreed device. Record TCP retransmits for the host. | Per-VM RX and TX; VM packet drops (new, below); workload goodput and loss | bit/s or bytes/s; drops and errors per second; loss % | Case 04 [metrics queries](04-network-oversubscription/ADMIN-GUIDE.md#8-metrics): *NIC throughput*, *Drops*, *Errors*, *Per-VM transmit/receive*; goodput and UDP loss from the workload output |
| Storage | Reads, writes, throughput and busy time if a relevant host block device is known. Otherwise record **N/A**. | Mapped VM disk IOPS, throughput and mean operation latency | IOPS; bytes/s; host busy fraction; VM latency in ms | Worker device queries below. Case 05 [VM-layer queries](05-storage-iops/ADMIN-GUIDE.md#5-metrics-vm-layer): *Total IOPS*, *Throughput*, *Read/Write latency ms* |

Review points for the same rows:
[Case 03](03-cpu-memory-oversubscription/ADMIN-GUIDE.md#example-review-points-agree-before-testing),
[Case 04](04-network-oversubscription/ADMIN-GUIDE.md#example-review-points-agree-before-testing),
[Case 05](05-storage-iops/ADMIN-GUIDE.md#example-review-points-agree-before-testing).
Record values on the matching results sheet:
[Case 03](03-cpu-memory-oversubscription/RESULTS-TEMPLATE.md#host-and-vm-signals-per-phase-from-the-verified-queries),
[Case 04](04-network-oversubscription/RESULTS-TEMPLATE.md#link-and-host-signals-each-transfer-counted-once-per-link-not-cluster-averages),
[Case 05](05-storage-iops/RESULTS-TEMPLATE.md#measurements).

## Optional counters

Verify each series exists on the installed version (type the prefix in the query
box); otherwise write N/A. Metric definitions:
[KubeVirt metrics](https://kubevirt.io/monitoring/metrics.html) and the
[node exporter](https://github.com/prometheus/node_exporter) disk statistics.

**VM packet drops** (use the same `NS`, `VM` and `INTERFACE` as the Case 04 VM
queries):

~~~promql
sum(rate(kubevirt_vmi_network_receive_packets_dropped_total{namespace="NS",name="VM",interface="INTERFACE"}[1m]))
sum(rate(kubevirt_vmi_network_transmit_packets_dropped_total{namespace="NS",name="VM",interface="INTERFACE"}[1m]))
~~~

**Worker block device.** Fill `DEVICE` only when the test owner can identify
the host device independently. Otherwise use the VM-disk queries.

~~~promql
rate(node_disk_reads_completed_total{instance="INSTANCE",device="DEVICE"}[1m])
rate(node_disk_writes_completed_total{instance="INSTANCE",device="DEVICE"}[1m])
rate(node_disk_read_bytes_total{instance="INSTANCE",device="DEVICE"}[1m])
rate(node_disk_written_bytes_total{instance="INSTANCE",device="DEVICE"}[1m])
rate(node_disk_io_time_seconds_total{instance="INSTANCE",device="DEVICE"}[1m])
~~~

The final query shows the fraction of time the device was busy. Compare trends
within each measurement layer since host and VM counters can count different operations.
