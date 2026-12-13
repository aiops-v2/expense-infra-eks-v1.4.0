#!/usr/bin/env bash
# Pre-check for the drills that use netem.sh (T4, T6, D15): does every node's kernel have sch_netem?
#
#   drills/traces/check-netem.sh            prints "<node>  OK" or "<node>  MISSING" per node
#
# How: kubectl debug node/<node> starts a short-lived pod on that node (namespace default, profile
# sysadmin = privileged, the node's root filesystem at /host). chroot /host runs the NODE's own
# modprobe, which loads sch_netem if the kernel has it (tc would load it the same way during a
# drill; it does nothing until a qdisc uses it). The debug pods are deleted at the end.
#
# MISSING: the module isn't installed on the node. On Amazon Linux 2023 the extra kernel modules
# come in the package kernel-modules-extra, which EKS nodes don't install. The fix (README of this
# folder / the class guide): install it through the node group's user data. Until then, skip
# T4, T6 and D15.
#
# Exit code: 0 if every node is OK, 1 otherwise.
set -euo pipefail
IMAGE=busybox:1.36

nodes=$(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
[ -n "$nodes" ] || { echo "no nodes (kubectl access?)" >&2; exit 2; }

rc=0
for n in $nodes; do
  out=$(kubectl debug "node/$n" --image="$IMAGE" --profile=sysadmin --attach=true --quiet -- \
    chroot /host sh -c 'if modprobe sch_netem 2>/dev/null || grep -qw sch_netem /proc/modules; then echo RESULT=OK; else echo "RESULT=MISSING kernel=$(uname -r)"; fi' 2>&1 || true)
  if printf '%s\n' "$out" | grep -q 'RESULT=OK'; then
    printf '%-50s OK\n' "$n"
  elif printf '%s\n' "$out" | grep -q 'RESULT=MISSING'; then
    printf '%-50s MISSING (%s)\n' "$n" "$(printf '%s\n' "$out" | sed -n 's/.*RESULT=MISSING //p')"
    rc=1
  else
    printf '%-50s UNKNOWN: %s\n' "$n" "$(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)"
    rc=1
  fi
done

# The debug pods stay (Completed) until deleted.
kubectl -n default get pods -o name | grep '^pod/node-debugger-' | xargs -r kubectl -n default delete --wait=false >/dev/null || true
exit "$rc"
