# PROD Kubernetes Rebuild Plan — 2026-12-16

## 1. Decision and status

**Decision:** rebuild the PROD Kubernetes cluster using this repository as the source of truth, rather than continuing the current open-ended etcd investigation.

**Execution status (updated 2026-12-17):** the third PROD build has been executed from the repository baseline. The fresh kubeadm cluster and the platform stages through Argo CD have been installed. All three nodes are Ready. Calico, MetalLB, Longhorn, Envoy Gateway, Vault, ESO, and Argo CD have been installed and their documented partial verification results are recorded below. This is not final production acceptance: Longhorn PVC/read-write and backup/restore tests were explicitly not performed; ESO end-to-end secret synchronization was explicitly not tested; Vault and ESO currently use the documented internal HTTP trade-off; Gateway DNS/TLS and Argo CD hardening remain outstanding. No application workloads have been restored or accepted.

The rebuild must follow the committed PROD configuration and the ordered procedures in [the PROD cluster build guide](../platform/prod-cluster-build.md). Do not improvise values from DEV or from the failed live cluster.

The existing cluster's exact current health and workload state are not asserted here. Treat the 2026-12-11 build record as historical evidence of what was installed and verified before the later incident, not proof of current health. The PROD status subsection in the DEV-to-PROD rollout guide contains older pre-deployment wording and is superseded by this dated status record: PROD was deployed and verified on 2026-12-11; its post-incident state is currently unverified.

## 2. Why the rebuild decision was made

The PROD cluster experienced intermittent etcd Raft-backed request stalls. The symptoms disappeared temporarily after recovery/restart activity and later returned.

Confirmed evidence from 2026-12-16:

- At approximately 08:27:26 UTC, the API server logged handler timeouts and canceled etcd KV/Range and KV/Txn requests. Some requests returned `Unavailable: etcdserver: request timed out` or `DeadlineExceeded`.
- etcd traces from the same episode showed multi-second Range operations. Examples included approximately 9.98 seconds for a TLSRoute registry read and 9.88 seconds for a GatewayClass read. The trace attributed almost all of the duration to `agreement among raft nodes before linearized reading`.
- Transactions also took approximately 1.56–3.67 seconds in that excerpt.
- Controller-manager, scheduler, Tigera Operator, Longhorn Global Manager, and Envoy Gateway lease-renewal failures followed API-server request timeouts. These are downstream effects of the API/etcd disruption, not evidence that those components independently caused the incident or that the etcd Pod restarted.
- The 08:27 excerpt did not contain a slow `fdatasync` warning. That particular incident therefore cannot be attributed directly to WAL sync from that excerpt alone.
- In a separate 08:33 UTC episode, etcd slow WAL `fdatasync` warnings (including approximately 2.11s and 5.72s) aligned closely with `linearizableReadLoop` waits for the ReadIndex response. This is strong temporal correlation, not proof of which internal operation caused the other.
- A later metrics sample around 08:49:30–08:50:30 UTC showed normal average WAL/backend commit activity and no new histogram observations above 1.024 seconds in the sampled minute. This supports an intermittent pattern; it does not establish what happened during the earlier stall.

The operator has already completed the relevant guest disk, filesystem, CPU, Proxmox/VM and tracing checks. Those checks did not establish a persistent hardware fault. Do not repeat them as generic troubleshooting or state that a disk failure was proven.

**Root cause remains undetermined.** The rebuild is an operational decision to return to a clean, repository-defined cluster state; it is not proof that kubeadm, Kubernetes configuration, etcd data corruption, or a particular storage component caused the incident.

For the detailed chronology and earlier 2026-12-15 evidence, see [the PROD etcd/control-plane incident record](./prod-etcd-control-plane-incident-2026-12-15.md).

## 3. Repository source of truth

Use these tracked sources for the rebuild:

- `config/prod/cluster.env.example` — cluster name, API endpoint, node subnet, Pod/Service CIDRs and MetalLB pool.
- `config/prod/nodes.env.example` — the three PROD node names and addresses.
- `config/prod/` — PROD-specific component manifests and values.
- `versions.env` — pinned component versions.
- `scripts/prod/setup-node.sh` and `scripts/common/04-validate-node.sh` — node bootstrap and prerequisite validation.
- [PROD cluster build guide](../platform/prod-cluster-build.md) — ordered kubeadm and platform installation procedure.
- [DEV-to-PROD rollout guide](../platform/dev-to-prod-runbook.md) — environment separation and acceptance rules.

Confirmed network inventory:

| Setting | Value |
|---|---|
| Control plane | `k8s-prod-master` / `10.11.119.5` |
| Worker 1 | `k8s-prod-w1` / `10.11.119.6` |
| Worker 2 | `k8s-prod-w2` / `10.11.119.7` |
| Node subnet | `10.11.119.0/24` |
| Gateway | `10.11.119.1` |
| API endpoint | `10.11.119.5:6443` |
| Pod CIDR | `172.21.0.0/16` |
| Service CIDR | `10.112.0.0/12` |
| PROD MetalLB pool | `10.11.119.246-10.11.119.250` |

The live network ranges still require the upstream LAN/VPN/routed-network overlap review described in the build guide. Confirm that prerequisite before initializing the replacement cluster.

## 4. Data and state preservation gates

A cluster reset can remove Kubernetes API objects without necessarily deleting the underlying application data. Conversely, preserving a disk does not guarantee that its data can be safely adopted by a new cluster. Treat these as separate recovery domains.

### 4.1 etcd and Kubernetes state

A verified etcd snapshot exists on the PROD master at:

- File: `/root/etcd-prod-recovery-current.db`
- SHA-256: `24b186b41577e5252c8f710c488b8ce13602e52efe4693b1de8cd378039df521`
- Snapshot status at capture: etcd 3.7.0, MVCC revision 1,142,508, approximately 29 MB.
- The live MVCC revision observed at that time was 1,143,187, so the snapshot was 679 revisions behind the live read.

This is a recovery checkpoint, not an exact copy of the latest live state and not a guarantee that every Kubernetes object or external application datum can be recovered. Preserve it and its metadata. Do not restore it over a newly initialized cluster as part of the clean rebuild unless a separate, reviewed restore decision is made.

Before reset, capture any required Kubernetes object manifests and state that are not already represented in Git. Never export secret values into this repository.

### 4.2 Longhorn and application data

The PROD nodes have separate Longhorn data filesystems on `/dev/sdb1`, mounted at `/var/lib/longhorn`. This storage is separate from the control-plane OS filesystem containing `/var/lib/etcd`.

Before any reset:

1. Inventory Longhorn volumes, replicas, PVs, PVCs, namespaces, workloads, and their reclaim policies.
2. Identify which application data must survive and where its authoritative copy or backup exists.
3. Verify that required backups are available and, where possible, perform a restore test to a separate target.
4. Decide explicitly whether the existing Longhorn disks and volume data will be preserved, exported, or intentionally discarded.
5. Record the exact disposition of each data set before removing Kubernetes objects.

**Do not format `/dev/sdb1`, delete `/var/lib/longhorn`, wipe Longhorn disks, delete volume replica data, or uninstall/replace Longhorn as a cleanup shortcut.** Reusing existing Longhorn data in a fresh cluster requires a separately validated adoption/recovery procedure. Do not assume the new cluster can automatically adopt old volumes.

### 4.3 Credentials and secrets

- Preserve required Vault data and recovery material outside the cluster before removing any Vault resources or storage.
- Do not copy DEV Vault data, unseal material, tokens, certificates, kubeconfigs, or application secrets into PROD.
- Do not commit credentials, unseal keys, tokens, kubeconfigs, join tokens, or generated Secret values.
- Reinitialize PROD Vault only as a separate, explicitly approved operation after its data-retention decision is complete.

## 5. Controlled rebuild phases

Do not run the phases until the operator has approved the maintenance window, data disposition, and destructive actions.

### Phase 0 — Freeze and record

- Stop application changes and deployment automation targeting PROD.
- Record the current PROD cluster context and node inventory.
- Capture the current node/pod state, API readiness, etcd health, storage state, and application-specific status if the API remains accessible.
- Inventory all workloads, namespaces, PVC/PV objects, Longhorn volumes, Gateway resources, MetalLB allocations, Vault state, ESO resources, and Argo CD configuration.
- Preserve required manifests, backup metadata, and the etcd snapshot outside the cluster.
- Confirm which data must survive and where it will be restored from.

### Phase 1 — Prepare the three nodes

- Follow the PROD node preparation and validation stages in the build guide.
- Confirm hostnames, static addresses, DNS, NTP, routes, firewall rules, MTU, package versions, containerd CRI and node prerequisites.
- Review the repository's PROD config and pinned versions before applying anything.
- Do not reformat disks or modify Longhorn data mounts during node preparation.

### Phase 2 — Retire the old Kubernetes control plane

This phase is destructive and must be separately approved at execution time.

- Confirm the intended cluster context and the exact three target nodes before running reset commands.
- Follow the reviewed reset sequence for kubeadm-managed control-plane and worker nodes.
- Treat etcd state under `/var/lib/etcd` as disposable only after the snapshot and required object/data preservation checks are complete.
- Do not run broad filesystem cleanup commands or wipe OS/Longhorn disks.
- Do not run `mkfs`, partitioning, disk wipe, or Longhorn replica deletion commands as part of kubeadm reset.
- If a node's state differs from the documented assumptions, stop and reconcile it before continuing.

This document intentionally does not provide a one-line destructive reset command. The exact command sequence must be reviewed against the live node state and the installed kubeadm version immediately before execution.

### Phase 3 — Rebuild Kubernetes from the repository

Follow the exact ordered procedure in [PROD cluster build guide](../platform/prod-cluster-build.md):

1. Bootstrap and validate all three nodes using the repository scripts.
2. Initialize the control plane using the committed PROD API address, Pod CIDR and Service CIDR.
3. Install the committed Calico configuration.
4. Generate a fresh, short-lived kubeadm join command and join both workers.
5. Verify all nodes, CoreDNS, Pod networking, Service networking, API readiness and etcd health.
6. Verify the active kubectl context before every mutating command.

Do not copy the old cluster's etcd data into the fresh cluster unless an explicit restore plan supersedes the clean rebuild.

### Phase 4 — Reinstall platform services

Use the tracked PROD manifests and values, in the order specified by the build guide:

1. MetalLB and the PROD-only address pool.
2. Longhorn, but only after the existing data-retention/adoption decision has been resolved.
3. Gateway API and Envoy Gateway.
4. Vault using a separately reviewed production persistence, TLS, availability, audit and backup design.
5. ESO and PROD-specific Vault authentication/policies.
6. Argo CD with private access and reviewed RBAC.

A component is complete only after its documented verification checks pass. Do not infer readiness from a successful `kubectl apply` or Helm command.

### Phase 5 — Restore workloads and accept PROD

- Restore application namespaces, workloads, policies, Gateway routes, and other required resources from reviewed manifests or backups.
- Restore application data from the selected authoritative backups or the validated Longhorn recovery/adoption procedure.
- Recreate production secrets through the approved Vault/ESO workflow; do not commit them.
- Validate PVC attachment and data integrity, service routing, Gateway/TLS, DNS, external access, monitoring, and backups.
- Complete the final acceptance checklist in the build guide.
- Update this repository with actual versions, commands, verification outputs, deviations, and the final recovery status.

## 5.1 Third PROD build execution record (2026-12-16 to 2026-12-17)

This section records the third PROD cluster build after the etcd/control-plane incident. The 2026-12-11 deployment remains historical evidence and is not used as proof of the rebuilt cluster's health.

### Kubernetes foundation

- Repository branch: `docs/prod-rebuild-after-etcd-incident-2026-12-16`.
- Operating system: Ubuntu 22.04.5 LTS on all three nodes.
- Kubernetes: v1.37.4; containerd: 2.4.2.
- All three nodes passed `scripts/prod/setup-node.sh` and `scripts/common/04-validate-node.sh`.
- A fresh control plane was initialized on `k8s-prod-master` at `10.11.119.5`, using Pod CIDR `172.21.0.0/16` and Service CIDR `10.112.0.0/12`.
- Calico v3.33.1 was installed from the committed PROD custom resources. Tigera status components were Available and the Calico pool was verified as `172.21.0.0/16`.
- Both workers joined. The verified node inventory is `k8s-prod-master` (.5), `k8s-prod-w1` (.6), and `k8s-prod-w2` (.7); all three were Ready at the latest check.
- MetalLB v0.16.2 was installed. Controller and all three speakers were Running. The committed PROD pool `10.11.119.246-10.11.119.250` and L2Advertisement were applied.

### Platform services

- **Longhorn v1.13.0:** installed with Helm v3.22.2. Required host packages/services were verified on all nodes. The `/dev/sdb1` ext4 filesystems mounted at `/var/lib/longhorn` were retained, not reformatted. All three Longhorn node disks were Ready and schedulable. The default `longhorn` StorageClass is configured for three replicas, ext4, Immediate binding, and Retain. No PVC provisioning/read-write test was performed by operator choice. Backup target and backup/restore verification remain outstanding; do not claim application data readiness.
- **Gateway API / Envoy Gateway v1.10.0:** matching Gateway API and Envoy Gateway CRDs were installed. The controller Deployment became Available. The committed GatewayClass `eg` was Accepted, Gateway `eg` became Programmed, and its Envoy proxy LoadBalancer Service received `10.11.119.246`. The current listener is HTTP-only; DNS, TLS, route restrictions, HTTPRoute/application validation remain pending.
- **Vault chart 0.35.0 / Vault 2.2.2:** three Raft replicas were deployed with three bound 4 GiB Longhorn PVCs. Shamir initialization used five shares with threshold three. The three members were verified as Raft voters, with `vault-0` leader and `vault-1`/`vault-2` followers; all three were reported initialized and unsealed. The listener uses internal HTTP (`tls_disable = 1`) as an explicit lab trade-off, not an approved production security posture. Keep Vault internal and do not place production application secrets in it until TLS and the remaining hardening work are completed.
- **External Secrets Operator 2.15.0:** all three ESO Deployments/Pods were Running and Ready; ESO CRDs were present. Vault KV v2, Kubernetes auth mount `prod-kubernetes`, role `eso-role`, policy `prod-eso-read`, TokenReview/TokenRequest RBAC, and ClusterSecretStore `vault-backend` were configured. The ClusterSecretStore reported `Ready=True` / `Valid`. The configured Vault endpoint is internal HTTP. End-to-end ExternalSecret synchronization was explicitly not tested; no test Secret or workload was created.
- **Argo CD v3.6.3:** installed from `config/prod/argocd/`. All seven Argo CD Pods were Running and Ready (1/1), with zero restarts. The six Deployments (`argocd-applicationset-controller`, `argocd-dex-server`, `argocd-notifications-controller`, `argocd-redis`, `argocd-repo-server`, and `argocd-server`) were each Available 1/1; the `argocd-application-controller` StatefulSet was Ready 1/1. All nine Services were `ClusterIP` with no external IP; `argocd-server` exposes ports 80 and 443 internally. No Git repository or Application was registered. The infrastructure repository must not be registered as an Argo CD source.

### Outstanding acceptance work

- Record the output of `kubectl get deployments,statefulsets -n argocd` and `kubectl get svc -n argocd` before asserting Argo CD Deployment availability and internal-only Service exposure for this rebuild.
- Do not create test PVCs, test workloads, test data, or ESO synchronization test resources unless the operator explicitly changes the current no-test decision.
- Configure and verify Vault TLS, audit logging, off-cluster encrypted snapshots, and restore.
- Configure Gateway DNS/TLS, restrict route attachment, and validate actual application HTTP routing when applications are restored.
- Review Argo CD access control, RBAC, TLS/access path, and admin credential rotation.
- Restore workloads and application data only through an approved recovery plan.
- Complete backup/restore and final application-level acceptance before describing PROD as production-ready.

## 6. Stop conditions

Stop the rebuild and reassess if any of the following occurs:

- The target kubeconfig/context or node identity is ambiguous.
- The etcd snapshot cannot be located or its recorded hash does not match.
- Required application data or Vault data has no confirmed backup/retention path.
- Longhorn disks contain data whose retention/adoption status is unknown.
- The live network overlaps the selected Pod, Service, or MetalLB ranges.
- The live node disk layout differs from the repository's assumptions.
- A command would format, wipe, delete, or overwrite data outside the explicitly approved scope.

## 7. Completion criteria

The rebuild is complete only when:

- All three PROD nodes are Ready and the API server and etcd pass readiness/health checks.
- Calico, CoreDNS, MetalLB, Longhorn, Gateway/Envoy, Vault, ESO and Argo CD pass their repository-defined checks.
- Required persistent data is restored and application-level integrity checks pass.
- Backups and restore procedures are verified.
- Production TLS, access controls, monitoring and alerting meet the approved requirements.
- The operator confirms that required workloads are operational.
- The incident and rebuild records are updated to reflect verified results.

**Current status:** the third PROD build was executed on 2026-12-16 to 2026-12-17. The infrastructure rebuild checkpoint is recorded above and in the [PROD cluster build guide](../platform/prod-cluster-build.md). Final production acceptance remains incomplete because the explicitly deferred Longhorn PVC/read-write and backup/restore tests, ESO synchronization test, Vault TLS/audit/backup hardening, Gateway DNS/TLS and route restrictions, Argo CD hardening, and application restoration/acceptance are outstanding. Do not describe PROD as production-ready.
