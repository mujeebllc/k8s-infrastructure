# PROD Control-Plane / etcd Incident — 2026-12-15

## Status

**Operational rebuild completed on 2026-12-16 to 2026-12-17; the original etcd root cause remains undetermined.**

The operator rebuilt PROD using `mujeebllc/k8s-infrastructure` as the canonical installation source. The third build execution record and its remaining acceptance gates are documented in [the PROD cluster build guide](../platform/prod-cluster-build.md) and [PROD Kubernetes Rebuild Plan — 2026-12-16](./prod-rebuild-plan-2026-12-16.md). The rebuild restored a repository-defined cluster state; it did not establish the underlying cause of the original etcd stalls.

This incident record is not a recovery report. Do not describe PROD as recovered or healthy until the operator verifies the replacement control plane, workloads, persistent data and required services.

The third rebuild was executed on 2026-12-16 to 2026-12-17 as recorded in the dated rebuild plan. This incident record does not authorize any additional destructive reset, etcd deletion, disk formatting, Longhorn cleanup, or VM recreation; any further destructive operation requires a separate review of live state and data-retention requirements.

## Environment

- Cluster: PROD
- Kubernetes: v1.37.4
- Container runtime: containerd 2.4.2
- Control plane: `k8s-prod-master` — `10.11.119.5`
- Workers: `k8s-prod-w1` — `10.11.119.6`; `k8s-prod-w2` — `10.11.119.7`
- Topology: one control-plane node and two workers; etcd is a single-member static-pod deployment.
- etcd data directory: `/var/lib/etcd`, on the control-plane VM's `/dev/sda1` ext4 filesystem.
- Longhorn data disk: `/dev/sdb1`; separate from the etcd data filesystem and mounted at `/var/lib/longhorn`.
- PROD VM disks are on SSD-backed `ssd1TB` LVM-thin storage; DEV VM disks are on HDD-backed storage.

## Confirmed incident evidence

All times below are UTC.

### 2026-12-15

1. etcd logged a slow WAL `fdatasync` at approximately **11:55:06.217**, duration **5.501861184 seconds** (configured warning threshold: 1 second).
2. etcd linearizable reads, MVCC range operations and transactions also showed multi-second delays. A later degraded period included Range operations around 2.13–2.34 seconds and a LeaseGrant around 3.28 seconds.
3. API-server etcd-backed operations timed out, including `etcdserver: request timed out`, DeadlineExceeded and context cancellation.
4. A kubelet event recorded an API-server liveness-probe failure (HTTP 500) referencing an etcd request timeout.
5. Around 11:55:14, kubelet reported multiple system containers in CrashLoopBackOff, including kube-controller-manager and networking/storage components. This was a wider disruption, not an isolated controller-manager symptom.
6. A separately inspected `--previous` controller-manager log showed a lease-renewal failure around 12:51:57. This is later than the original 11:55 event and is not proof of the controller-manager's exact exit cause at 11:55.

### 2026-12-16

1. At approximately **06:20:46–06:21:03**, API-server etcd-backed KV/Range and KV/Txn requests timed out with DeadlineExceeded, context cancellation and `etcdserver: request timed out`. Scheduler, controller-manager and Tigera Operator subsequently failed lease renewals and lost leadership.
2. At approximately **07:21:30–07:21:58**, etcd logged WAL `fdatasync` delays including 2.18s, 4.65s and 22.88s. A ReadIndex timeout and registry Range requests taking approximately 7–14 seconds followed. The etcd readiness endpoint returned HTTP 503 because a linearizable read timed out.
3. At approximately **07:40–07:48**, API-server etcd requests and etcd Range/ReadIndex operations again showed multi-second delays. WAL sync warnings included approximately 2.98s, 1.73s and 6.88s.
4. At approximately **08:13:03–08:13:19**, etcd Range traces took approximately 13.9–15.9 seconds. Almost all recorded duration was in `agreement among raft nodes before linearized reading`; in-memory index lookup was only tens of milliseconds. A WAL segment creation message at 08:13:22 is not, by itself, evidence of a WAL sync failure.
5. At approximately **08:27:26**, API-server handlers timed out and canceled etcd KV/Range and KV/Txn requests. Some etcd requests returned `Unavailable: etcdserver: request timed out` or DeadlineExceeded. In etcd traces from the same episode, Range operations took approximately 1.7–9.98 seconds, with the trace step `agreement among raft nodes before linearized reading` accounting for almost all of the delay. Transactions took approximately 1.56–3.67 seconds.
6. Controller-manager, scheduler, Tigera Operator, Longhorn Global Manager and Envoy Gateway lease-renewal failures occurred as downstream effects of API-server request timeouts. These are not evidence of independent application failures or an etcd Pod restart.
7. The 08:27 etcd excerpt did **not** contain a slow `fdatasync` warning. That specific episode cannot be attributed directly to WAL sync from the available excerpt.
8. In a separate episode around **08:33**, slow WAL `fdatasync` warnings of approximately 2.11s and 5.72s aligned closely with `linearizableReadLoop` waits for ReadIndex responses. Later examples around 08:33:48–08:33:53 showed similar timing. This is strong temporal correlation, but does not prove whether WAL persistence blocks ReadIndex progress or another internal delay affects both.
9. A metrics sample from approximately **08:49:30–08:50:30** showed normal average WAL/backend commit activity and no new histogram observations above 1.024 seconds during that sampled minute. This was after the 08:27 disruption and does not describe the incident window. It supports an intermittent rather than continuously degraded pattern.

## Causal interpretation

**Confirmed immediate failure path:**

1. etcd Raft-backed linearizable reads and transaction processing experience multi-second delays.
2. API-server etcd-backed requests wait, then time out or are canceled.
3. API-server handlers and Lease operations fail.
4. Controllers and operators fail lease renewal and stop leading; kubelet restarts affected containers.

The control-plane/operator restarts are downstream symptoms of API-server/etcd request failures. They are not evidence that etcd itself restarted.

**Strongly correlated but not proven causal:** slow WAL `fdatasync` and ReadIndex/linearizable-read delays coincide in the 08:33 episode.

**Not established:** the internal etcd mechanism that causes the intermittent delay, and whether WAL persistence directly blocks Raft progress or both are affected by another etcd execution delay. The 08:27 excerpt has no slow-`fdatasync` warning, so the two episodes must not be collapsed into a single proven WAL-root-cause claim.

## Investigation completed

The operator and assistant already investigated the following. Do not repeat these checks without a specific new hypothesis:

- CPU utilization, steal and I/O pressure sampling.
- Scheduler tracing for etcd threads.
- Block request issue/completion tracing for the control-plane disk.
- Available ext4 and JBD2 tracepoint inventory and tracing attempts.
- Guest disk latency and filesystem checks.
- Kernel journal review for the incident window.
- Proxmox LVM-thin capacity/metadata review.
- VM disk/QEMU and VM pause checks.

The completed checks did not establish a persistent hardware fault or prove that the SSD, Proxmox storage, filesystem, CPU or VM pause was the root cause. The guest trace did record long flush completion in a captured interval, but that alone does not prove the root cause of each etcd incident. Do not repeat completed hardware-path checks as generic troubleshooting or label this a confirmed disk failure.

## Snapshot and data-preservation checkpoint

A snapshot was created and verified before further recovery decisions:

- File on PROD master: `/root/etcd-prod-recovery-current.db`
- SHA-256: `24b186b41577e5252c8f710c488b8ce13602e52efe4693b1de8cd378039df521`
- etcd version: 3.7.0
- Snapshot MVCC revision: 1,142,508
- Size: approximately 29 MB
- Live MVCC revision observed at capture: 1,143,187 (679 revisions ahead of the snapshot)

This is a recovery checkpoint, not an exact copy of the latest live state or a guarantee that all objects/data can be recovered. Preserve it. Do not restore it over a fresh cluster as part of the clean rebuild unless a separate reviewed restore decision is made.

Longhorn data uses the separate `/dev/sdb1` filesystems mounted at `/var/lib/longhorn`. Its retention and adoption must be decided separately from etcd/Kubernetes reset. Do not format or wipe these filesystems or delete Longhorn replica data as part of a kubeadm reset.

## Rebuild decision and current state

The operator chose and executed a third PROD build from the canonical repository during 2026-12-16 to 2026-12-17. The current build record documents Kubernetes v1.37.4, all three nodes Ready, and the installed platform components through Argo CD. The current state and verification details are maintained in [the PROD cluster build guide](../platform/prod-cluster-build.md).

This rebuild is an operational replacement of the cluster, not a root-cause fix. The intermittent etcd Raft/WAL delay mechanism remains undetermined. Do not claim that the original issue was caused by SSD hardware, Proxmox storage, ext4, or Kubernetes corruption.

The snapshot checkpoint remains historical recovery material. Preserve it and its metadata; do not treat it as the source of truth for the rebuilt cluster or restore it without a separate reviewed decision.

The rebuilt cluster is not yet at final production acceptance. In particular, Longhorn PVC/read-write and backup/restore tests were not performed, ESO end-to-end synchronization was not tested, Vault/ESO still use internal HTTP, Gateway DNS/TLS and route restrictions remain pending, Argo CD hardening remains pending, and application workloads have not been restored/accepted. The operator explicitly declined the Longhorn PVC/read/write and ESO synchronization tests; do not recreate those tests unless that decision changes.

The rebuild does not authorize unrelated destructive cleanup. Preserve remaining data and recovery material, and review the live state before any further reset, disk, VM, etcd, or Longhorn operation.

## Closure criteria

Close this incident only after the replacement PROD cluster passes the repository acceptance checklist, required persistent data and workloads are restored and verified, backup/restore checks pass, and the operator confirms service recovery. Record actual command results and deviations in the rebuild plan and PROD build guide.
