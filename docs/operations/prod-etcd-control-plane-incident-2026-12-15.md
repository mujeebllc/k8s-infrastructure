# PROD Control-Plane / etcd Incident — 2026-12-15

## Status

**Open. PROD has not been recovered.**

This record is intentionally not a recovery report. The operator explicitly corrected an earlier assistant statement that the cluster had recovered: the graceful VM restart did not restore the PROD cluster to a confirmed healthy state. Do not describe PROD as recovered or healthy until the operator verifies the control plane and workloads.

No `kubeadm reset`, etcd reinitialization, API server restart, or other destructive rebuild action is authorized by this record.

## Environment

- Cluster: PROD
- Kubernetes: v1.37.4
- Container runtime: containerd 2.4.2
- Control plane: `k8s-prod-master` — `10.11.119.5`
- Workers: `k8s-prod-w1` — `10.11.119.6`; `k8s-prod-w2` — `10.11.119.7`
- Topology: one control-plane node and two workers; etcd is a single-member static-pod deployment.
- etcd data directory: `/var/lib/etcd`, on the control-plane VM's `/dev/sda1` ext4 filesystem.
- Longhorn data disk: `/dev/sdb1`; this is separate from the etcd data filesystem.
- Proxmox VM storage: PROD VM disks are on SSD-backed `ssd1TB` LVM-thin storage; DEV VM disks are on HDD-backed storage.

## Confirmed incident evidence

All times below are UTC on 2026-12-15.

1. etcd logged a slow WAL `fdatasync` at approximately **11:55:06.217**, with a measured duration of **5.501861184 seconds** (the configured warning threshold was 1 second).
2. etcd linearizable reads, MVCC range operations and transactions also showed multi-second delays. A later degraded period included range operations around 2.13–2.34 seconds and a LeaseGrant around 3.28 seconds.
3. The API server's etcd-backed operations timed out, including errors containing `etcdserver: request timed out`, DeadlineExceeded and context cancellation.
4. A kubelet event recorded an API server liveness-probe failure (HTTP 500); the event references the etcd request timeout.
5. Around 11:55:14, kubelet reported multiple system containers in CrashLoopBackOff, including `kube-controller-manager` and several networking/storage components. This shows a wider disruption, not an isolated controller-manager symptom.
6. A separately inspected `--previous` controller-manager log showed a lease-renewal failure around **12:51:57**, which is later than the original 11:55 event. It must not be used as proof of the controller-manager's exact exit cause at 11:55.

## Investigation completed

The operator and assistant investigated the incident using existing guest-level evidence. The following work has already been performed and should not be repeated without a specific new hypothesis:

- CPU utilization, steal and I/O pressure sampling.
- Scheduler tracing for etcd threads.
- Block request issue/completion tracing for the control-plane disk.
- Available ext4 and JBD2 tracepoint inventory and tracing attempts.
- Guest disk latency and filesystem checks.
- Kernel journal review for the incident window.
- Proxmox LVM-thin capacity/metadata snapshot review.

The sampled guest CPU and I/O measurements did not establish sustained saturation or a persistent disk fault. The block trace included a later flush outlier, but it was not captured during the original 11:55 event and does not explain the 5.5-second `fdatasync`. The Proxmox `ssd-thin` pool snapshot showed approximately 65% data allocation and 32% metadata allocation; these capacity figures do not demonstrate thin-pool exhaustion and do not measure latency.

The DEV cluster uses HDD-backed VM storage and did not exhibit the same reported PROD incident. PROD uses SSD-backed VM storage. This comparison is relevant but does not by itself prove or exclude a storage-path problem.

## Recovery attempts and current state

- A graceful shutdown/restart sequence for the PROD VMs was attempted.
- The operator states that this did **not** recover PROD.
- An etcd snapshot/backup was created before further recovery decisions. The exact snapshot filename, timestamp, location and integrity-verification result should be recorded by the operator; this document does not invent them.
- Current node readiness, API server readiness, etcd health, workload availability and persistent-volume state have **not** been confirmed as healthy in this incident record.

Do not infer recovery from VM boot completion, a running container, or a node showing `Ready` in isolation. Record the actual outputs of the API server readiness checks, etcd health checks, node/pod state and required application/storage checks before declaring recovery.

## Root-cause assessment

**Confirmed:** etcd WAL synchronization stalled for approximately 5.5 seconds. API server etcd requests timed out, the API server liveness probe failed, and kubelet reported multiple system components in CrashLoopBackOff.

**Not established:** the underlying cause of the WAL sync delay. Existing evidence does not prove a failing SSD, Proxmox storage fault, VM pause, CPU starvation, ext4 defect, or Kubernetes/kubeadm corruption. The fact that sampled guest-level checks were normal does not identify the cause.

The incident remains open. Do not label the cause as a disk failure or claim that the issue is fixed without additional evidence.

## Operational guardrails

Until a recovery plan is agreed:

- Do not run `kubeadm reset`.
- Do not delete or recreate `/var/lib/etcd`.
- Do not reinitialize etcd or restore a snapshot over the existing data directory without an explicit, reviewed recovery procedure.
- Do not restart etcd or the API server merely as an exploratory action.
- Preserve the existing etcd snapshot and incident logs.
- Avoid repeating completed guest CPU, disk, filesystem and trace checks.
- Any corrective change must be based on a specific finding, documented, and reflected in the infrastructure repository.

## Next work

1. Establish and record the actual current PROD state, without assuming recovery.
2. Preserve the snapshot metadata and confirm that the backup is usable before any restore is considered.
3. Continue the investigation from the existing incident timeline and evidence. Focus only on evidence that can discriminate between the remaining hypotheses; do not repeat completed checks.
4. Define a controlled recovery procedure only after the current state and backup are understood.
5. Update this record with verified results and close it only after the operator confirms service recovery.
