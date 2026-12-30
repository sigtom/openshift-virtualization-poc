# Builds a JSON Patch that restores ONLY the five KubeDescheduler spec fields
# that Case 07 touched, from the snapshot taken before the test (ADMIN-GUIDE 4).
# Metadata, annotations, other spec fields and status are left alone.
#
# Run it only after 07c (mode back to Predictive).
#
# Usage (restore_mode=false keeps mode Predictive for the owner to decide):
#   CUR_RV=$(oc get kubedescheduler cluster -n openshift-kube-descheduler-operator \
#              -o jsonpath='{.metadata.resourceVersion}')
#   jq --arg rv "$CUR_RV" --argjson restore_mode false \
#      -f descheduler/07d-restore-touched-fields.jq \
#      "$LL_EVIDENCE/kubedescheduler-snapshot.json" > "$LL_EVIDENCE/restore.patch.json"
#
# Guards (the API server applies the patch all-or-nothing):
#   1. resourceVersion must still equal CUR_RV;
#   2. each touched field must still hold EXACTLY the Case 07 Predictive value.
# If a guard fails, nothing changes. Do not edit the guards: someone else
# changed the object. Stop and review with its owner.
#
# Fields present in the snapshot get their snapshot value back; fields absent
# from the snapshot are removed. With restore_mode=false, mode is not touched
# (stays Predictive). Use restore_mode=true only with the owner's approval,
# because a snapshot mode of Automatic resumes the previous policy at once.
.spec as $snap
| [ {op: "test", path: "/metadata/resourceVersion", value: $rv},
    {op: "test", path: "/spec/mode", value: "Predictive"},
    {op: "test", path: "/spec/deschedulingIntervalSeconds", value: 30},
    {op: "test", path: "/spec/profiles", value: ["KubeVirtRelieveAndMigrate"]},
    {op: "test", path: "/spec/profileCustomizations",
     value: {devActualUtilizationProfile: "PrometheusCPUCombined",
             devDeviationThresholds: "AsymmetricLow",
             devEnableSoftTainter: true,
             thresholdPriority: -999999999}},
    {op: "test", path: "/spec/evictionLimits", value: {node: 1, total: 1}} ]
  + ( ["deschedulingIntervalSeconds", "profiles", "profileCustomizations", "evictionLimits"]
      + (if $restore_mode then ["mode"] else [] end)
      | map( . as $f
             | if ($snap | has($f))
               then {op: "add", path: ("/spec/" + $f), value: $snap[$f]}
               else {op: "remove", path: ("/spec/" + $f)}
               end ) )
