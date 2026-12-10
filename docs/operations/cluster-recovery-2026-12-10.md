# DEV Cluster Recovery Record — 2026-12-10

## Incident summary

The DEV Kubernetes cluster experienced an interruption following a power outage. After the VMs restarted, the control plane was intermittently unavailable. The investigation focused on etcd health and storage latency because the API server reported etcd-related readiness and communication failures.

This record documents observed symptoms and verified recovery state. It does not claim that a physical disk failure or a single definitive root cause was established.

## Environment

- Cluster: DEV
- Kubernetes: v1.37.4
- Container runtime: containerd 2.4.2
- Control plane: k8s-dev-master (10.11.119.2)
- Workers: k8s-dev-w1 (10.11.119.3), k8s-dev-w2 (10.11.119.4)
- CNI: Calico
- Persistent storage: Longhorn

## Symptoms observed

### API server and etcd

- The API server verbose readiness check reported the etcd check as failed while other readiness checks were responding.
- API server logs showed etcd gRPC connection/TLS handshake timeouts.
- etcd logs showed slow WAL synchronization and transaction processing.
- The kube-apiserver static pod/container had restarted repeatedly during the recovery period. A later container inspection showed it running, but that alone was not treated as proof of control-plane health.

### Host storage latency

Host I/O measurements showed severe latency during the affected period:

- Read await around 100 ms.
- Write await around 344 ms in one sample.
- I/O utilization around 82%, with some samples above 100%.
- I/O wait around 59–65%.
- I/O pressure was high; one recorded sample showed avg10 around 77.56 and full avg10 around 70.62.
- etcd WAL fdatasync operations took approximately 1.27–3.3 seconds.
- etcd transaction durations ranged from approximately 0.5 to 5 seconds.

These measurements establish severe storage I/O latency during the investigation. They do not establish whether the underlying cause was a physical disk fault, host contention, virtualization/storage behavior, or another issue.

## Investigation and recovery verification

The investigation used Kubernetes and container-runtime checks to distinguish a running process from a healthy control plane:

- Inspected kube-apiserver container state with crictl.
- Inspected containerd tasks.
- Reviewed etcd logs for WAL synchronization and transaction latency.
- Checked API server live and ready endpoints, including verbose readiness checks.
- Checked node readiness and cluster-wide pod status.
- Checked Longhorn node health and scheduling state.

After recovery:

- The API server /readyz?verbose check completed with all reported checks passing.
- All three Kubernetes nodes reported Ready.
- etcd, kube-apiserver, kube-controller-manager, kube-scheduler, CoreDNS, kube-proxy, and Calico workloads were running.
- Longhorn node resources reported Ready and schedulable.
- Existing Longhorn-backed persistent volumes remained present and bound.
- MetalLB, Envoy Gateway, and other previously installed cluster components were running again.

The cluster was considered recovered only after API server readiness and node/workload checks succeeded. A process showing Running was not sufficient evidence on its own.

## Operational conclusions

1. The incident exposed a control-plane dependency on storage latency: etcd WAL and transaction delays coincided with API server etcd communication and readiness failures.
2. The evidence supports severe I/O latency as a major observed condition, but not a definitive physical-storage root cause.
3. After a power interruption, verify etcd, API server readiness, node health, and persistent storage before resuming installation work.
4. Avoid unnecessary control-plane restarts or component reinstalls while the cluster is recovering; collect logs and health evidence first.
5. Longhorn replication and persistent volumes are not substitutes for independent backups.

## Recovery verification commands

Useful post-restart checks:

    kubectl get nodes -o wide
    kubectl get pods -A -o wide
    kubectl get --raw='/livez?verbose'
    kubectl get --raw='/readyz?verbose'
    kubectl get pvc -A
    kubectl get nodes.longhorn.io -n longhorn-system

For etcd and API server container-level investigation on the control-plane node:

    sudo crictl ps -a --name kube-apiserver
    sudo crictl ps -a --name etcd
    sudo crictl logs --tail=100 CONTAINER_ID

Replace CONTAINER_ID with the ID returned by crictl. Review host I/O latency and pressure alongside etcd logs when API server readiness reports etcd failures.

## Scope and limitations

This document records the observed DEV incident and recovery on 2026-12-10. It is not a formal hardware diagnosis, a benchmark, or proof that the underlying storage issue cannot recur. Continue monitoring I/O latency and etcd health, and establish independent backup and restore procedures for critical persistent data.
