# Administrator guide: source-only host recovery

> **Status: automatic recovery verified on 4.22.** Redfish fencing, a new VM
> instance on a healthy destination, its guest login prompt and source-node
> recovery were exercised. After the latest run, cleanup was held for review; an
> earlier rehearsal completed fixture cleanup. The 4.21 procedure was
> documentation-reviewed; **vxflexos / Block / RWX provisioning remains unverified**.
> The pause and evidence commands in this version were checked only against local
> sample data.

Reference for commands and safety detail. The step-by-step flow is the
[runbook](RUNBOOK.md); this guide does not repeat it. This case **really
power-cycles a server**; you own approval, the abort rule and escalation.

## Prepare

~~~sh
export OPNS=openshift-workload-availability   # operator project
# VM project and name: demo defaults for the new example. For a reused VM,
# set both to that VM's own project and name.
export VMNS=host-recovery-lab VM=recovery-vm
# Created by this test? Set to true only after you create the example VM.
export CREATED_VM=false
export SOURCE='REPLACE_SOURCE_NODE' TARGET='REPLACE_TARGET_NODE'
export SOURCE_IP="$(oc get node "$SOURCE" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
~~~

For SSH, use SOURCE's **InternalIP** from **Compute → Nodes → SOURCE → Details**
and the approved SSH key for that host. Verify a new host-key prompt against
the administrator's known fingerprint before accepting it.

### Design (source-only)

- NodeHealthCheck selects **exactly one** approved non-control-plane SOURCE
  worker: `worker` Exists, `control-plane` and `master` DoesNotExist, and the
  dedicated label `host-recovery-lab.example.com/source=case02` (SOURCE only).
- TARGET is a separate healthy virtualization host **outside** the selector. It
  is never labelled, fenced, faulted, or given a BMC credential here.
- TARGET is the healthy destination checked ahead of time. The scheduler can
  pick another approved healthy host with shared storage access and capacity.
  Record the actual destination; it must differ from SOURCE and stay outside the selector.
- `maxUnhealthy: 1` (accepted by server dry-run; the Red Hat 4.21
  Workload Availability documentation describes it). It is mutually exclusive
  with `minHealthy`, which is not set. It is safe only because exactly one node
  is selected, so verify the selection every time.
- FAR template: `fence_redfish`, action `reboot`, `OutOfServiceTaint`, mapping
  for SOURCE only, plus the value-less `--ssl-insecure` flag for SOURCE only
  (self-signed BMC example; see [BMC TLS mode](#bmc-tls-mode)). The Secret holds
  `--username` and `--password`; those keys are not repeated in `sharedparameters`.
- Client VM storage: **vxflexos, Block, ReadWriteMany**.
- The selected VM (`VMNS`/`VM`) restarts automatically: run strategy **Always** or
  **RerunOnFailure**. **Manual** does not restart, so it is ineligible.

### Files

Apply only the file a step names; never the folder. Fill and create the
private copies in `$HOME/poc-private/case02` (runbook, section A), not the files
in the checkout.

| File | Use |
| --- | --- |
| `manifests/00-namespace.yaml` | Only for the new example, if its project does not exist |
| `manifests/00a-subscription-fence-agents-remediation.yaml` | Only if FAR is missing |
| `manifests/00b-subscription-node-health-check.yaml` | Only if NHC is missing |
| `manifests/01-far-template.yaml` | Fill SOURCE node, BMC host, Systems id |
| `manifests/02-nhc-paused.yaml` | Ships paused, `maxUnhealthy: 1` |
| `manifests/03-recovery-vm.yaml` | Only if no existing VM fits; ships Halted |

### Operator check

Reuse existing installs, namespace and OperatorGroup; modify nothing that exists.

~~~sh
oc get csv -n "$OPNS" | grep -Ei 'fence-agents|node-healthcheck'
oc get operatorgroup,subscription -n "$OPNS"
~~~

Installed Operators view (preparation only; it does not show that fencing works):

![Fence Agents Remediation Operator installed and Succeeded](images/02-fencing-operator-succeeded.png)

![Node Health Check Operator installed and Succeeded](images/03-healthcheck-operator-succeeded.png)

If **one** operator is missing, create only its Subscription, then approve only
the intended InstallPlan and wait for `Succeeded`:

~~~sh
oc create -f manifests/00a-subscription-fence-agents-remediation.yaml   # only if FAR is missing
oc create -f manifests/00b-subscription-node-health-check.yaml          # only if NHC is missing
oc get installplan -n "$OPNS" -o custom-columns=NAME:.metadata.name,CSV:.spec.clusterServiceVersionNames,APPROVED:.spec.approved
oc patch installplan REPLACE_INSTALLPLAN_NAME -n "$OPNS" --type=merge -p '{"spec":{"approved":true}}'
~~~

### Schema check

~~~sh
oc explain fenceagentsremediationtemplate.spec.template.spec
oc explain nodehealthcheck.spec
~~~

Confirm FAR `agent`, `remediationStrategy`, `retrycount`, `retryinterval`,
`timeout`, `sharedparameters`, `nodeparameters`, `nodeSecretNames`; and NHC
`selector`, `maxUnhealthy`, `minHealthy`, `unhealthyConditions`, `pauseRequests`,
`remediationTemplate`. A missing or renamed field means **stop and adapt**.

### Overlap and controller checks

For an existing workload cluster, use the approved maintenance window to
move workloads that cannot tolerate a reboot off SOURCE before labeling it.
Verify that everything left can be interrupted and that the remaining
workers can carry the load with SOURCE offline. Check available CPU and
memory for the test VM on TARGET and verify its shared storage access.

Read full selectors. Change nothing that exists.

~~~sh
oc get nodehealthcheck -o jsonpath='{range .items[*]}{.metadata.name}{" selector="}{.spec.selector}{"\n"}{end}'
oc get machinehealthcheck -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{" selector="}{.spec.selector}{"\n"}{end}'
oc get fenceagentsremediationtemplate -A
oc get selfnoderemediationtemplate -A    # only if that CRD is installed
oc get nodes --show-labels | grep 'host-recovery-lab.example.com/source'   # none before you label SOURCE
oc get node "$SOURCE" "$TARGET" -o jsonpath='{range .items[*]}{.metadata.name}{" unschedulable="}{.spec.unschedulable}{" taints="}{.spec.taints}{"\n"}{end}'
oc get nodes
oc get pods -n "$OPNS" -o wide
~~~

**Stop** if any other NodeHealthCheck, MachineHealthCheck, Machine
auto-remediation or controller could act on SOURCE or TARGET, if SOURCE is
already unschedulable, or if the label already exists. A custom MachineHealthCheck also
disables NHC. Do not edit existing controllers without a locally approved design.

Every node other than SOURCE must be Ready, TARGET must have room for the VM,
the shared storage must stay reachable from TARGET, and a Ready NHC controller
and a Ready FAR controller must run on a node **other than SOURCE**. Check the
installed operator's supported placement; do not patch its Deployment ad hoc.
If SOURCE hosts the only controller replica, stop.

Also review SOURCE's pods: all must be disposable and approved, since the
fence affects everything on it.

~~~sh
oc get pods -A --field-selector spec.nodeName="$SOURCE" -o wide
~~~

### Selected VM checks

Run before the fault, with `VMNS` and `VM` set. They only read the selected VM;
other VMs in the project are not inspected. For a reused VM, a failed check
means choose another VM or the disposable example. Never patch the VM.

~~~sh
oc get vm "$VM" -n "$VMNS" -o jsonpath='{.spec.runStrategy}{" running="}{.spec.running}{"\n"}'
oc get vmi "$VM" -n "$VMNS" -o jsonpath='{.status.nodeName}{"\n"}'
oc get vm "$VM" -n "$VMNS" -o jsonpath='{range .spec.template.spec.volumes[*]}{.name}{" pvc="}{.persistentVolumeClaim.claimName}{" dv="}{.dataVolume.name}{"\n"}{end}'
oc get pvc -n "$VMNS" REPLACE_CLAIM_NAME -o custom-columns=NAME:.metadata.name,CLASS:.spec.storageClassName,MODE:.spec.volumeMode,ACCESS:.spec.accessModes
~~~

Run the last command once per claim name listed (a DataVolume uses a claim of
the same name; the cloud-init disk has no claim and is allowed). Pass when: the
node is SOURCE; every claim is `vxflexos`,
`Block`, `ReadWriteMany`; and the run strategy is `Always` or `RerunOnFailure`
(`Manual` fails; an empty strategy with only `running` is not assumed eligible).
The new example is the one exception to the node and strategy rows **before** its
Start: it is Halted with no VMI. Start it from the console, then run the checks;
the strategy should now read `Always`.

<a id="private-directory-and-ca"></a>

### Private directory

Run these steps in the same **Bash session on your Linux administration
workstation**, in this order: Private directory, BMC mapping, Fencing Secret,
BMC TLS mode. `PRIV` exists only in the shell that set it. If a later block says
the private folder is missing, return here.

`mktemp -d` creates a private folder outside the checkout. This path needs no CA
file.

~~~sh
umask 077
PRIV=$(mktemp -d)
~~~

### BMC mapping

Needs the previous step. Read-only `GET`s; nothing is reset. `curl` prompts for
the password. The self-signed example uses HTTPS with `--insecure`, scoped to
the **approved SOURCE BMC endpoint**. This keeps HTTPS encryption and skips
certificate identity verification for that endpoint. Paste the block after
creating the private folder.

~~~sh
if [ -n "${PRIV:-}" ] && [ -d "$PRIV" ] && [ -O "$PRIV" ]; then
  read -r -p 'BMC username: ' BMC_USER
  curl --insecure --user "$BMC_USER" --fail --silent --show-error \
    https://REPLACE_SOURCE_BMC_HOST/redfish/v1/Systems
  curl --insecure --user "$BMC_USER" --fail --silent --show-error \
    https://REPLACE_SOURCE_BMC_HOST/redfish/v1/Systems/REPLACE_SOURCE_SYSTEM_ID | jq '{UUID, SerialNumber, AssetTag, PowerState, HostName}'
  oc get node "$SOURCE" -o jsonpath='{.status.nodeInfo.systemUUID}{"\n"}'
else
  echo 'Stop: no private folder. Run "Private directory" first.' >&2
fi
~~~

**Before configuring fencing:** confirm the BMC host is SOURCE's, the Redfish
Systems ID matches the one in the template, and the Redfish `UUID` matches
SOURCE's `systemUUID`. Also match
`SerialNumber` or `AssetTag` to the owner's asset record. A swapped mapping
power-cycles the wrong server. If it cannot be matched, confirm another way or
**stop**.

### Fencing Secret

SOURCE only; never create or reference a TARGET credential. Values never go in
the repository or argv. The name must not already exist.

Needs [Private directory](#private-directory) first and a passed BMC mapping
check. Paste the whole block at once. If the private folder (`PRIV`) is unset,
missing, not yours or not owner-only (mode 700), the block prints one line and
reads or writes nothing. Otherwise every step is chained, so a failure stops the
rest.

~~~sh
if [ -n "${PRIV:-}" ] && [ -d "$PRIV" ] && [ -O "$PRIV" ] \
   && [ "$(stat -c %a "$PRIV")" = 700 ]; then
  umask 077
  read -r -p 'BMC username: ' u && printf '%s' "$u" > "$PRIV/source.user" &&
  read -r -s -p 'BMC password: ' p && printf '%s' "$p" > "$PRIV/source.pass" && echo &&
  oc create secret generic case02-bmc-source -n "$OPNS" \
    --from-file=--username="$PRIV/source.user" --from-file=--password="$PRIV/source.pass" &&
  oc label secret case02-bmc-source -n "$OPNS" host-recovery-lab.example.com/case=02
  unset u p
else
  echo 'Stop: no valid private folder. Run "Private directory" first.' >&2
fi
~~~

Use a least-privilege BMC account allowed to read power state and reset. Keep
`$PRIV` until the TLS check is done, then securely remove it.

<a id="bmc-certificate-trust"></a>

### BMC TLS mode

For a self-signed BMC certificate with no issuing CA, use the value-less
`--ssl-insecure` flag for the approved SOURCE BMC endpoint. For a trusted
certificate, drop `--insecure` from the workstation requests and use its
trusted CA bundle. Remove `ssl_insecure=1` from the status request and the
`--ssl-insecure` entry from the template, and use the FAR image's CA trust.

**1. Read-only check now.** Run `status` from a **Ready FAR manager pod on a
node other than SOURCE**, with credentials on stdin. Record that pod for later
log capture. First check the selected pod and the installed agent metadata.

~~~sh
POD=$(oc get pods -n "$OPNS" -o json | jq -r --arg source "$SOURCE" '
  [.items[]
   | select(.metadata.name | startswith("fence-agents-remediation-controller-manager-"))
   | select(.spec.nodeName != $source)
   | select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))]
  | first | .metadata.name // empty')
if [ -n "$POD" ]; then
  oc get pod "$POD" -n "$OPNS" -o wide &&
    oc exec -n "$OPNS" "$POD" -c manager -- fence_redfish -o metadata |
    grep -Ei 'systems[-_]uri|ssl[-_]insecure|action'
else
  echo 'Stop: no Ready FAR manager pod off SOURCE.' >&2
fi
~~~

Confirm the pod is Ready off SOURCE and that the metadata lists the Systems
URI, insecure TLS and action options. Then run the read-only request:

~~~sh
if [ -n "${POD:-}" ] && [ -n "${PRIV:-}" ] && [ -s "$PRIV/source.user" ] && [ -s "$PRIV/source.pass" ]; then
  printf 'ip=%s\nusername=%s\npassword=%s\nsystems-uri=/redfish/v1/Systems/%s\nssl_insecure=1\naction=status\n' \
    REPLACE_SOURCE_BMC_HOST "$(cat "$PRIV/source.user")" "$(cat "$PRIV/source.pass")" REPLACE_SOURCE_SYSTEM_ID \
    | oc exec -i -n "$OPNS" "$POD" -c manager -- fence_redfish
else
  echo 'Stop: select the FAR pod and complete the Fencing Secret step first.' >&2
fi
~~~

Require `Status: ON`. An empty `$POD`, an option missing from the metadata or
any other result means **stop**. Record the bypass as an approved host-specific
exception on the results sheet.

**2. Where the flag persists.** In the FAR template, under
`spec.template.spec.nodeparameters`, as `--ssl-insecure` with an empty value for
SOURCE only (the shipped [`01-far-template.yaml`](manifests/01-far-template.yaml)
already has it):

~~~yaml
      nodeparameters:
        --ssl-insecure:
          REPLACE_SOURCE_NODE: ""
~~~

NHC creates a short-lived FenceAgentsRemediation object from the template during
remediation. Save the setting on the template for future remediations.

**Existing Case 02 setup only.** For a new setup, continue to A5 of the runbook
with the supplied template. To update the existing template, first confirm
the test's health check is paused and FAR is idle:

~~~sh
oc get nodehealthcheck case02-host-recovery -o jsonpath='{.spec.pauseRequests}{"\n"}'
oc get fenceagentsremediation -n "$OPNS"
~~~

Continue only if both reads succeed, `pauseRequests` includes
`case02-setup-hold`, and there are no remediation objects in the namespace.
If the template already has the correct flag, use the readback below. Otherwise
open the existing template:

~~~sh
oc edit fenceagentsremediationtemplate case02-far-redfish-reboot -n "$OPNS"
~~~

Add the entry shown above alongside `--ip` and `--systems-uri`, with SOURCE's exact
node name in place of `REPLACE_SOURCE_NODE`. Save the same entry in your private
manifest. Read the saved resource back and confirm the empty string is mapped
to SOURCE only:

~~~sh
oc get fenceagentsremediationtemplate case02-far-redfish-reboot -n "$OPNS" \
  -o jsonpath='{.spec.template.spec.nodeparameters}{"\n"}'
~~~

### Dry-run

Run after filling placeholders. Server dry-runs check admission; they do not
prove BMC connectivity or storage availability.

~~~sh
P="$HOME/poc-private/case02"
grep -n '^[^#]*REPLACE_' "$P/01-far-template.yaml" "$P/02-nhc-paused.yaml"   # expect no output
oc create --dry-run=server -f "$P/01-far-template.yaml"
oc create --dry-run=server -f "$P/02-nhc-paused.yaml"
oc create --dry-run=server -f "$P/03-recovery-vm.yaml"    # only if creating the VM
~~~

### Create

Each name must return **NotFound** first; an authorization error is not proof of
absence. If anything exists, find out whose it is instead of overwriting it.

~~~sh
oc get fenceagentsremediationtemplate case02-far-redfish-reboot -n "$OPNS"
oc get nodehealthcheck case02-host-recovery
oc create -f "$HOME/poc-private/case02/01-far-template.yaml"
oc create -f "$HOME/poc-private/case02/02-nhc-paused.yaml"
~~~

While paused NHC reports observed/healthy 0/0; do not use counts. Confirm
`pauseRequests` holds `case02-setup-hold` and the Disabled condition is False.

![Paused policy: source-only selector, max unhealthy one, and 300-second conditions](images/04-paused-healthcheck.png)

## Evidence capture

The remediation object is created and deleted by NHC and may be gone before
anyone looks. Start three watch terminals before the fault (runbook C4). Each
terminal is a new shell, so each block first sets the values it needs.

**Administrator terminal** (the one with the Prepare values): make the private
evidence folder and save the "before" values.

~~~sh
mkdir -p "$HOME/.local/state" && EVID=$(mktemp -d "$HOME/.local/state/case02-evidence.XXXXXX") && echo "EVID=$EVID"
oc get vmi "$VM" -n "$VMNS" -o jsonpath='{.metadata.uid}{"\n"}' | tee "$EVID/vmi-before.uid"
oc get node "$SOURCE" -o jsonpath='{.status.nodeInfo.bootID}{"\n"}' | tee "$EVID/source-boot-before.txt"
~~~

Copy the printed folder path. Paste it in place of `PASTE_EVIDENCE_FOLDER`
below and in the runbook's fault step (C5).

**Terminal A**, remediations:

~~~sh
export OPNS=openshift-workload-availability EVID='PASTE_EVIDENCE_FOLDER'
test -d "$EVID" && oc get fenceagentsremediation -n "$OPNS" --watch --output-watch-events -o json > "$EVID/far.json"
~~~

**Terminal B**, the selected VM only:

~~~sh
export VMNS='PASTE_VM_PROJECT' VM='PASTE_VM_NAME' EVID='PASTE_EVIDENCE_FOLDER'
test -d "$EVID" && oc get vmi -n "$VMNS" --field-selector metadata.name="$VM" --watch --output-watch-events -o json > "$EVID/vmi.json"
~~~

**Terminal C**, the SOURCE node:

~~~sh
export EVID='PASTE_EVIDENCE_FOLDER'
test -d "$EVID" && oc get nodes -l host-recovery-lab.example.com/source=case02 --watch --output-watch-events -o json > "$EVID/nodes.json"
~~~

Each watch keeps running and prints nothing. If one returns to the prompt at
once, its folder path is wrong: fix it and start it again.

**Confirm the watches**, in the administrator terminal, before the fault:

~~~sh
jq -r 'select(.type == "ADDED") | .object.metadata.uid' "$EVID/vmi.json"
jq -r 'select(.type == "ADDED") | .object.metadata.name' "$EVID/nodes.json"
~~~

**Expected:** the "before" VMI UID, then SOURCE's name. `far.json` is normally
still empty. If either line is missing, stop; do not cause the fault.

Also check the BMC event log (power-cycle time) and SOURCE's boot ID afterwards.

<a id="read-the-evidence"></a>

### Read the evidence

After the watches are stopped (runbook D2), in the administrator terminal. This
uses only this run's records: the remediation for SOURCE that this health check
created after the fault started, and the VM's **new** instance. The "before"
instance that the watch listed at start is excluded.

~~~sh
FAULT=$(cat "$EVID/fault-start.txt")
REM_UID=$(jq -r --arg src "$SOURCE" --arg t "$FAULT" '
  select(.object.metadata.creationTimestamp >= $t)
  | select(.object.metadata.name == $src or .object.metadata.annotations["remediation.medik8s.io/node-name"] == $src)
  | select(any(.object.metadata.ownerReferences[]?; .kind == "NodeHealthCheck" and .name == "case02-host-recovery"))
  | .object.metadata.uid' "$EVID/far.json" | sort -u)
FENCE_AT=$(jq -r --arg uid "$REM_UID" 'select(.object.metadata.uid == $uid) | .object.status.conditions[]?
  | select(.type == "FenceAgentActionSucceeded" and .status == "True") | .lastTransitionTime' "$EVID/far.json" | sort -u)
NEW_UID=$(oc get vmi "$VM" -n "$VMNS" -o jsonpath='{.metadata.uid}')
NEW_AT=$(jq -r --arg uid "$NEW_UID" --arg old "$(cat "$EVID/vmi-before.uid")" '
  select($uid != $old and .object.metadata.uid == $uid) | .object.metadata.creationTimestamp' "$EVID/vmi.json" | sort -u)
printf 'remediation=%s\nfence_success=%s\nnew_vmi=%s created=%s\n' "$REM_UID" "$FENCE_AT" "$NEW_UID" "$NEW_AT" | tee "$EVID/readout.txt"
n() { printf '%s\n' "$1" | grep -c .; }
if [ "$(n "$REM_UID")" != 1 ] || [ "$(n "$FENCE_AT")" != 1 ] || [ "$(n "$NEW_AT")" != 1 ]; then echo "BLOCKED: evidence missing or ambiguous"
elif [[ "$FENCE_AT" < "$NEW_AT" ]]; then echo "ORDER OK: fence succeeded before the new VMI was created"
elif [ "$FENCE_AT" = "$NEW_AT" ]; then echo "TIE: same second; see the BMC rule below"
else echo "FAIL: the new VMI was created before the fence succeeded"; fi
~~~

How to read it:

- **ORDER OK:** fence-before-restart is shown for this run.
- **BLOCKED:** a value is missing, or more than one remediation, success time
  or new instance matched. Do not pick one by hand. Record **Blocked**.
- **TIE:** both times fall in the same second. Only then may the BMC event log
  decide: if it clearly shows the reset before the new VMI's creation time,
  record that and Pass the order check; otherwise **Blocked**. The BMC log never
  replaces missing or ambiguous remediation evidence.
- **FAIL:** record **Fail**.

## The fault and what to watch

Fault: `sudo systemctl stop kubelet` over native SSH as `core` on SOURCE, after
verifying the service is enabled and active:

~~~sh
# Refresh the address after reboot; DHCP may assign a different one.
export SOURCE_IP="$(oc get node "$SOURCE" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
ssh core@"$SOURCE_IP" 'systemctl is-enabled kubelet; systemctl is-active kubelet'
~~~

Do not use `oc debug` as a recovery path afterwards; the kubelet is down. The
guest keeps running until the power-cycle, which is why fencing must precede
the restart. Typical sequence: node Unknown, NHC unhealthy after 300 s
(`Remediating`, observed 1, healthy 0), a remediation for SOURCE, FAR taints the
node and runs the agent (up to 3 tries of up to 60 s), then the out-of-service
taint, then the VM restarts elsewhere. No outage time is promised. If no
remediation follows by the agreed limit, abort and escalate.

~~~sh
oc logs -n "$OPNS" "$POD" -c manager --since=30m
oc get events -n "$OPNS" | grep -i remediation
~~~

**Back-out:** only before a remediation exists, `sudo systemctl start kubelet`
over SSH or the BMC console. Never force-delete the VMI, node or finalizers, and
never reboot by hand as an automatic pass.

## Abort and pause

Pausing stops **new** remediations. It does not cancel one in flight, and while
paused NHC skips cleanup of remediation objects for healthy nodes, so pausing
too early can leave the object and taints in place.

- **Normal end:** wait for the object to be gone, SOURCE Ready and taints
  cleared, **then** pause (runbook D3; its CLI block keeps other owners'
  reasons and refuses to write if the health check changed meanwhile).
- **Abort before a remediation exists:** pause, then back out the fault.
- **Abort with a remediation in flight:** escalate to the owner at the budget
  limit. The owner decides whether to remove the pause so cleanup can finish or
  to restore the host through the BMC console. Manual recovery is **Fail**.
- Before any deletion, confirm controllers are quiet and the BMC reports `On`.

## Who removes the cordon

You cordon SOURCE in the runbook, so you own that cordon. Uncordon when SOURCE is
healthy, and only if no one else has cordoned it since.

If the temporary remediation object is already gone, use **Home → Events**,
select **openshift-workload-availability**, and filter **Fence agent**. Save the
event promptly. Use the [evidence readout](#read-the-evidence) for
fence-before-restart timestamps.

![Retained event reports successful fencing; keep the captured remediation conditions for timing evidence](images/07-fence-succeeded.png)

## Cleanup

After the remediation is complete and NHC is paused again. Remove only what you
created and recorded.

| Object | Action |
| --- | --- |
| NodeHealthCheck `case02-host-recovery`, FAR template `case02-far-redfish-reboot` | Delete once no remediation object exists |
| Secret `case02-bmc-source` | Delete the test-created Secret only |
| Selected VM (`VM` in `VMNS`) | Delete only if you created it as the example; a reused VM, its disks and project stay unchanged |
| Node label `host-recovery-lab.example.com/source` | Remove from SOURCE |
| Cordon on SOURCE | Uncordon when healthy, only if you own it |
| Evidence, `$PRIV` and filled copies | Keep evidence private; securely remove `$PRIV`; keep or delete `$HOME/poc-private/case02` with the owner |
| Operators, `openshift-workload-availability`, OperatorGroup | **Keep** (shared) |

~~~sh
oc delete nodehealthcheck case02-host-recovery
oc delete fenceagentsremediationtemplate case02-far-redfish-reboot -n "$OPNS"
oc delete secret case02-bmc-source -n "$OPNS"
if [ "${CREATED_VM:-false}" = true ]; then oc delete vm "$VM" -n "$VMNS"; fi   # skipped for a reused VM
oc label node "$SOURCE" host-recovery-lab.example.com/source-
~~~

## Reference sources

| Component | Reference |
| --- | --- |
| Red Hat docs (4.21) | [Fence Agents Remediation](https://docs.redhat.com/en/documentation/workload_availability_for_red_hat_openshift/4.21-0/html/remediation_fencing_and_maintenance/fence-agents-remediation-operator-remediate-nodes), [Node Health Check](https://docs.redhat.com/en/documentation/workload_availability_for_red_hat_openshift/4.21-0/html/remediation_fencing_and_maintenance/node-health-check-operator) |
| Upstream | [NHC v0.12.0](https://github.com/medik8s/node-healthcheck-operator/tree/v0.12.0), [FAR v0.8.0](https://github.com/medik8s/fence-agents-remediation/tree/v0.8.0) (reference versions only; installed versions govern) |
