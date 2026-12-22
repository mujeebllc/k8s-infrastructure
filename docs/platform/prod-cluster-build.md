# PROD Kubernetes Cluster Build Guide

## 1. Scope and status

This guide builds the separate PROD cluster using the same three-VM topology and component sequence validated in DEV, with PROD-specific node addresses and cluster network ranges.

**Current rebuild status (2026-12-17):** this is the third PROD build, executed after the etcd/control-plane incident. The 2026-12-11 deployment record immediately below is retained as historical evidence only. In the rebuilt cluster, all three Kubernetes v1.37.4 nodes are Ready; Calico v3.33.1 and MetalLB v0.16.2 are installed; Longhorn v1.13.0 is installed with all three disks Ready/schedulable; Envoy Gateway v1.10.0 is installed with GatewayClass Accepted and Gateway Programmed at `10.11.119.246`; Vault chart 0.35.0 / Vault 2.2.2 has three initialized, unsealed Raft voters; ESO 2.15.0 is installed and its Vault ClusterSecretStore reports Valid/Ready; Argo CD v3.6.3 is installed and all seven observed Pods are Running/Ready. This is an infrastructure rebuild checkpoint, not final production acceptance. No Longhorn PVC/read-write test or backup/restore test was performed; no ESO synchronization test was performed; Vault/ESO use internal HTTP; Gateway DNS/TLS and Argo CD hardening remain pending. All six Argo CD Deployments were Available 1/1, the application-controller StatefulSet was Ready 1/1, and all nine Services were ClusterIP with no external IP; argocd-server exposes ports 80 and 443 internally.

**Historical cert-manager note:** cert-manager was installed during the preceding PROD rebuild. It was not installed or redeployed as part of this third PROD build (2026-12-16 to 2026-12-17). This is a historical deployment note only; cert-manager is not part of the current PROD installation sequence.

**Status (2026-12-11):** the PROD Kubernetes v1.37.4 control plane and both workers are deployed; all three nodes are Ready. Calico v3.33.1 is installed and healthy with the PROD pool `172.21.0.0/16`. MetalLB v0.16.2 is installed and its controller and speakers are Running. The PROD address range `10.11.119.246-10.11.119.250` is reserved by the operator, and its IPAddressPool/L2Advertisement resources are applied. A temporary LoadBalancer Service successfully received `10.11.119.246`; external client connectivity has not yet been recorded as tested. Each PROD node has a dedicated 30 GiB ext4 filesystem mounted persistently at `/var/lib/longhorn`. Longhorn v1.13.0 is installed with Helm v3.22.2; its components are Running, all three nodes are labeled for default disk creation, and the default StorageClass uses `Retain`. Longhorn node disks are Ready and schedulable, and a 1 GiB dynamic PVC passed write/read plus cross-node Pod rescheduling from `k8s-prod-w2` to `k8s-prod-w1`; the original test data remained readable. The test namespace, PVC, PV, and Longhorn volume were cleaned up. Backup/restore testing remains pending. Envoy Gateway v1.10.0 is now installed in `envoy-gateway-system`; its Deployment is Available (1/1), its Pod is Running (1/1), and the Gateway API/Envoy Gateway CRDs are present. A temporary HTTP-only PROD Gateway baseline is committed under `config/prod/envoy-gateway/` and has been applied successfully. GatewayClass `eg` is Accepted, Gateway `eg` is Programmed, and its Envoy proxy Service received MetalLB address `10.11.119.246`. The Envoy Gateway Deployment and Pod are Available/Running (1/1). From the Windows Wi-Fi client (`192.168.254.191`), `Test-NetConnection 10.11.119.246 -Port 80` returned `TcpTestSucceeded: True` on 2026-12-11. This confirms external TCP reachability to the HTTP listener, not HTTPRoute or application response behavior. No HTTPRoute or application exposure has been configured. DNS and TLS remain pending. The HTTP baseline is for initial parity/testing only and is not an approved production ingress posture. Later stages remain instructions until verified.

The repository is an infrastructure record. It is not an Argo CD application source and must not be registered with Argo CD.

## 2. Confirmed PROD topology

| Node | Hostname | Address | Role |
|---|---|---|---|
| Control plane | `k8s-prod-master` | `10.11.119.5/24` | Control plane |
| Worker 1 | `k8s-prod-w1` | `10.11.119.6/24` | Worker |
| Worker 2 | `k8s-prod-w2` | `10.11.119.7/24` | Worker |

| Network setting | PROD value |
|---|---|
| Node subnet | `10.11.119.0/24` |
| Default gateway | `10.11.119.1` |
| API endpoint | `10.11.119.5:6443` |
| Pod CIDR / Calico IPv4 pool | `172.21.0.0/16` |
| Service CIDR | `10.112.0.0/12` |
| Calico release baseline | `v3.33.1` |
| Kubernetes minor baseline | `1.37` |

The DEV cluster uses node subnet `10.11.119.0/24`, Pod CIDR `172.20.0.0/16`, and Service CIDR `10.96.0.0/12`. PROD's selected Pod and Service CIDRs are distinct from those DEV ranges.

The PROD master reported its default route via `10.11.119.1` on `eth0`, with source address `10.11.119.5`. Route lookups for the candidate Pod and Service addresses selected that default gateway. This only describes the host's current routing decision. It does not prove that the upstream LAN, VPNs, or other routed networks have no overlapping allocations. Confirm that separately before cluster initialization.

## 3. Important architecture constraints

- This is the same topology as DEV: one control-plane VM and two worker VMs. It is **not control-plane HA**. Loss of `k8s-prod-master` makes the Kubernetes API/control plane unavailable until recovery.
- Keep DEV and PROD as separate clusters with separate kubeconfigs, certificates, bootstrap tokens, CNI state, MetalLB pools, storage, Vault initialization material, Vault data, ESO identities, and Argo CD credentials.
- Do not copy DEV's live cluster state, credentials, certificates, tokens, kubeconfig, Vault data, or secret values.
- PROD MetalLB uses the separately selected range `10.11.119.246-10.11.119.250`, reserved by the operator on the Proxmox-managed network. Keep this range excluded from Cloud-Init VM address allocation. DEV uses `10.11.119.8-10.11.119.12`; do not reuse it.
- Longhorn disk path and capacity must be confirmed on the PROD VMs before applying storage values. The DEV values file is a reference, not automatic proof that the same disk layout is suitable for PROD.
- Production Vault must use TLS and a reviewed availability/backup design. Do not copy the DEV single-node, HTTP listener values unchanged.
- Argo CD may later manage application/GitOps repositories. It must not manage this infrastructure documentation repository.

## 4. Stage 0: network and VM preflight

On each PROD VM, verify hostname, addresses, and routes:

```bash
hostnamectl --static
ip -br -4 addr
ip -4 route
```

Expected node addresses are listed in `config/prod/nodes.env.example`.

From the PROD master, verify the interface and gateway:

```bash
ip -4 route
ip route get 10.11.119.1
```

Before proceeding, have the network owner confirm that these ranges do not overlap any LAN, VPN, remote-site, or routed network:
- Pod CIDR: `172.21.0.0/16`
- Service CIDR: `10.112.0.0/12`

The PROD master route lookup alone is not sufficient to approve these ranges.

## 5. Stage 1: bootstrap all three nodes

Use Ubuntu 22.04 or 24.04 supported by the repository scripts. Confirm static hostnames and addresses are already configured. From the repository root on each VM, run:

```bash
sudo bash scripts/prod/setup-node.sh
sudo bash scripts/common/04-validate-node.sh
```

Run on:
1. `k8s-prod-master` (`10.11.119.5`)
2. `k8s-prod-w1` (`10.11.119.6`)
3. `k8s-prod-w2` (`10.11.119.7`)

The bootstrap installs the node prerequisites, containerd, kubelet, kubeadm, and kubectl. It does not initialize or join the cluster. The scripts use the versions in the repository's `versions.env`; review the pinned Kubernetes minor and package choices before running them.

Check that all nodes can reach one another and that TCP 6443 will be permitted from workers to the control plane.

## 6. Stage 2: initialize the PROD control plane

Run only on `k8s-prod-master`, after confirming the node and Pod/Service ranges:

```bash
sudo kubeadm init \
  --apiserver-advertise-address=10.11.119.5 \
  --pod-network-cidr=172.21.0.0/16 \
  --service-cidr=10.112.0.0/12 \
  --kubernetes-version=v1.37.4 \
  --cri-socket=unix:///run/containerd/containerd.sock
```

This command assumes the DEV-tested Kubernetes patch `v1.37.4` remains available and approved. Check the installed package version on all three nodes first; all kubeadm/kubelet/kubectl versions must be compatible. Do not run this command twice if the first attempt fails. Inspect the cluster state and error before deciding on recovery.

Configure kubectl for the administrative user on the control plane:

```bash
mkdir -p "$HOME/.kube"
sudo cp -i /etc/kubernetes/admin.conf "$HOME/.kube/config"
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"
kubectl get nodes -o wide
```

The control-plane node remained NotReady until Calico was installed; the PROD control plane is now Ready.

## 7. Stage 3: install Calico v3.33.1

Use the same Tigera Operator installation method validated in DEV. Run on `k8s-prod-master`:

```bash
kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/v3_projectcalico_org.yaml
kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/tigera-operator.yaml
kubectl apply -f config/prod/calico/custom-resources.yaml
```

The tracked PROD custom resource manifest sets the default IPv4 pool to exactly `172.21.0.0/16`, matching the Pod CIDR passed to kubeadm. Do not substitute the DEV pool.

Wait for Tigera components to become available:

```bash
kubectl get tigerastatus
kubectl get pods -n calico-system -o wide
kubectl get nodes -o wide
```

The PROD installation was verified on 2026-12-11: all six reported Tigera status components were Available, and all three nodes became Ready with Calico node pods Running. Do not install a second CNI.

## 8. Stage 4: join PROD workers

On the control plane, generate a fresh join command:

```bash
sudo kubeadm token create --print-join-command
```

Run the generated command with `sudo` on `k8s-prod-w1` and `k8s-prod-w2`. The command contains a short-lived token and must not be committed to Git or pasted into documentation.

Verify from the control plane:

```bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get --raw='/readyz?verbose'
```

All three PROD nodes joined successfully and were verified Ready on 2026-12-11.

## 9. Stage 5: install MetalLB

MetalLB v0.16.2 is installed; its controller and all three speakers were verified Running. The operator selected and reserved `10.11.119.246-10.11.119.250` on the Proxmox-managed `10.11.119.0/24` network. Keep this range out of Cloud-Init VM allocations. DEV uses `10.11.119.8-10.11.119.12`; the PROD pool is separate and excludes the PROD node addresses `.5`, `.6`, and `.7`.

The selected range is recorded in `config/prod/cluster.env.example`. The tracked `config/prod/metallb-pool.yaml` defines the PROD IPAddressPool and L2Advertisement. Apply it from the repository root and verify the resources before testing a temporary LoadBalancer Service.

Install the same MetalLB release validated in DEV (v0.16.2) only after reviewing compatibility and the official release manifests:

```bash
kubectl apply -f https://raw.githubusercontent.com/metallb/metallb/v0.16.2/config/manifests/metallb-native.yaml
kubectl wait -n metallb-system --for=condition=Ready pod -l app=metallb,component=controller --timeout=180s
kubectl wait -n metallb-system --for=condition=Ready pod -l app=metallb,component=speaker --timeout=180s
```

Apply the reviewed PROD pool manifest from the repository root and verify:

```bash
kubectl get pods -n metallb-system -o wide
kubectl get ipaddresspools,l2advertisements -n metallb-system
```

A temporary `metallb-test` LoadBalancer Service was created and received `10.11.119.246`, confirming allocation from the PROD pool. The temporary Service and Deployment were then deleted. This verifies address allocation; separately test HTTP reachability from an appropriate client network before declaring external service connectivity validated. Do not use the DEV pool.

## 10. Stage 6: install Longhorn

**Installation verified (2026-12-11):** Helm CLI v3.22.2 was installed on `k8s-prod-master` using the official Helm 3 installation script. The Longhorn Helm release `longhorn` is deployed in `longhorn-system` using chart/application version v1.13.0 and `config/prod/longhorn-values.yaml`. The observed Longhorn manager, CSI, engine-image, instance-manager, global-manager, driver-deployer, and UI Pods were all Running/Ready. All three Kubernetes nodes are Ready and carry `node.longhorn.io/create-default-disk=true`. The default `longhorn` StorageClass is marked default, allows expansion, and has reclaim policy `Retain`. The separate `longhorn-static` StorageClass has reclaim policy `Delete`. Disk discovery and schedulability were verified on all three Longhorn nodes. A 1 GiB dynamically provisioned PVC reached Bound, its Longhorn volume became Healthy, and a test file was written and read. The test Pod was deleted and recreated on a different worker (`k8s-prod-w2` to `k8s-prod-w1`); the volume detached from the original node, attached Healthy on the new node, and the same test file remained readable. The test namespace, PVC, PV, and Longhorn volume were then removed. Backup target configuration and backup/restore testing remain outstanding, so storage is not yet accepted for production data.


DEV uses Longhorn v1.13.0 and a three-replica default StorageClass. Use that release as the starting point only after compatibility review.

The three PROD VMs originally had only a 52.2 GB OS disk (`/dev/sda`). A separate 30 GiB virtual disk was then hot-attached to each VM and detected as `/dev/sdb`. On each node, `/dev/sdb` was confirmed blank (`wipefs -n` returned no signatures and `parted` reported no disk label), partitioned with GPT, and given one full-disk partition `/dev/sdb1`. Each partition was formatted as ext4 with label `longhorn-storage` and `mkfs.ext4 -m 0`.

Observed filesystem UUIDs:

| Node | Partition | Filesystem | UUID | Capacity |
|---|---|---|---|---:|
| `k8s-prod-master` | `/dev/sdb1` | ext4 | `cebfa2c1-6c72-43c0-a57e-c0479971fb49` | 30 GiB |
| `k8s-prod-w1` | `/dev/sdb1` | ext4 | `d4d621e7-9105-4be3-93e8-966dbc9e4959` | 30 GiB |
| `k8s-prod-w2` | `/dev/sdb1` | ext4 | `5fd92091-112d-4f05-88da-a65934508931` | 30 GiB |

The filesystem creation and UUIDs were verified with `lsblk -f` and `blkid` on all three nodes. Each filesystem is now mounted at `/var/lib/longhorn` using its UUID in `/etc/fstab`; `findmnt --verify --verbose` completed without errors or warnings. The mount is `rw,noatime`, and each node reports `shared` mount propagation for both `/var/lib/kubelet` (through its containing root filesystem) and `/var/lib/longhorn`. `open-iscsi` and `nfs-common` are installed, `iscsid` is enabled and active, and `dm_crypt` is loaded and configured to load at boot. No multipath maps were present; `multipathd` was disabled after confirming this environment does not use multipath. The three nodes were labeled `node.longhorn.io/create-default-disk=true`. The PROD values file sets the default data path to `/var/lib/longhorn/`, three default replicas, and `persistence.reclaimPolicy: Retain`. The DEV values file is a reference, not automatic proof that the same disk layout is suitable for PROD.

Prepare a PROD-specific Longhorn values file with:
- Production-approved disk path and node enrollment policy.
- Replica count compatible with the three available storage nodes and required resilience.
- StorageClass reclaim policy and replica defaults approved for workloads.
- Tolerations/node scheduling policy reviewed for the PROD topology.
- Backup target configured and tested before production data is stored.

Longhorn v1.13.0 chart guidance specifies Helm 3 for installation and upgrades. Do not use Helm 4 for this chart. Helm v3.22.2 is installed and verified on `k8s-prod-master`. For a fresh node, use the official Helm 3 installation script and verify `helm version --short` reports a `v3.x` release before installing from the repository root after reviewing the PROD values:

```bash
helm repo add longhorn https://charts.longhorn.io
helm repo update
kubectl create namespace longhorn-system
source versions.env
helm upgrade --install longhorn longhorn/longhorn \\
  --namespace longhorn-system \\
  --version "${LONGHORN_CHART_VERSION}" \\
  --values config/prod/longhorn-values.yaml \\
  --wait \\
  --timeout 15m
```

Install the node prerequisites on all three nodes (`open-iscsi`, `nfs-common`, `iscsid`, and `dm_crypt`), following the [Longhorn prerequisites](../storage/longhorn.md). Do not disable multipath services if the host intentionally uses multipath storage. Label each approved node only after its storage path has been checked:

```bash
kubectl label node k8s-prod-master node.longhorn.io/create-default-disk=true
kubectl label node k8s-prod-w1 node.longhorn.io/create-default-disk=true
kubectl label node k8s-prod-w2 node.longhorn.io/create-default-disk=true
```

Verify all Longhorn nodes are Ready and schedulable. Create a test PVC, write/read a test file, reschedule the Pod, and verify persistence. Configure and test backups and restore. Do not claim production storage readiness until restore has been tested.

## 11. Stage 7: install Gateway API and Envoy Gateway

**Installation and external TCP verification complete (2026-12-11):** Envoy Gateway v1.10.0 is installed in `envoy-gateway-system`. The `envoy-gateway` Deployment is Available (1/1), and its Pod is Running (1/1). Gateway API and Envoy Gateway CRDs are present. The tracked PROD baseline at `config/prod/envoy-gateway/` has been applied: GatewayClass `eg` is Accepted, Gateway `eg` is Programmed, and its HTTP listener on port 80 is Accepted/Programmed. The Envoy proxy LoadBalancer Service received `10.11.119.246` from the PROD MetalLB pool. From the Windows Wi-Fi client (`192.168.254.191`), `Test-NetConnection 10.11.119.246 -Port 80` returned `TcpTestSucceeded: True`. This confirms TCP reachability to the listener; it does not yet validate an HTTPRoute or application response. The Gateway currently has zero attached routes.

The tracked baseline intentionally mirrors the DEV GatewayClass/Gateway pattern: GatewayClass `eg`, Gateway `eg` in `envoy-gateway-system`, HTTP listener on port 80, and routes allowed from all namespaces. This is a temporary parity/testing configuration, not a production-ready public entry point. DNS and TLS are not configured. Before real application exposure, restrict which namespaces may attach routes, select the application hostname, configure a trusted TLS certificate, and change the listener to HTTPS.

For reference, the controller was installed with Helm:

```bash
helm upgrade --install eg oci://docker.io/envoyproxy/gateway-helm \
  --version 1.10.0 \
  --namespace envoy-gateway-system \
  --create-namespace

kubectl wait --namespace envoy-gateway-system \
  --for=condition=Available deployment/envoy-gateway \
  --timeout=5m
```

The tracked baseline was applied from the repository root:

```bash
kubectl apply -k config/prod/envoy-gateway/
```

Verification commands:

```bash
kubectl get gatewayclass
kubectl get gateway -n envoy-gateway-system
kubectl describe gateway eg -n envoy-gateway-system
kubectl get svc -n envoy-gateway-system
```

External TCP reachability was checked from Windows:

```powershell
Test-NetConnection 10.11.119.246 -Port 80
```

DNS, HTTPS/TLS, namespace route restrictions, HTTPRoute attachment, and application response testing remain pending. Do not claim these are complete until separately configured and verified.

## 12. Stage 8: install PROD Vault (initial Raft bootstrap)

**PROD Vault bootstrap verified (2026-12-11):** config/prod/vault/values.yaml deploys HashiCorp Vault chart 0.35.0 / Vault 2.2.2 with three Integrated Raft replicas and 4 GiB Longhorn PVCs. All three replicas were initialized as one cluster; `vault-0` is leader and `vault-1` and `vault-2` are followers, all voting members, as verified with `vault operator raft list-peers`. The replicas were unsealed using the original cluster unseal key shares. The listener still uses temporary internal HTTP (`tls_disable = 1`) for bootstrap. This is not an approved production security posture. Do not expose Vault outside the cluster or place production application secrets in it while TLS is disabled.

The values file is committed to this infrastructure repository for configuration tracking. This repository is not an Argo CD source and must not be registered with Argo CD.

Install from the repository root after confirming the file is present:

```bash
helm repo add hashicorp https://helm.releases.hashicorp.com
helm repo update

helm upgrade --install vault hashicorp/vault \
  --namespace vault \
  --create-namespace \
  --version 0.35.0 \
  --values config/prod/vault/values.yaml
```

The three Raft members use the Vault internal headless Service addresses in their retry_join configuration. After installation, verify that all three Pods and PVCs are created and inspect their node placement:

```bash
kubectl get pods -n vault -o wide
kubectl get pvc -n vault
kubectl get statefulset -n vault
```

Initialize only vault-0 after the StatefulSet is ready. Securely preserve the generated initialization output outside Git. Unseal the initial member, then verify that vault-1 and vault-2 join the same Raft cluster. Do not independently initialize the other members. Verify Raft peer membership and quorum before proceeding to ESO integration.

The three-node Kubernetes topology has one control-plane and two worker VMs. A three-member Vault Raft cluster provides Vault-level quorum across its members, but does not make the Kubernetes control plane highly available. Confirm replica placement across distinct nodes and understand the storage failure domains. Longhorn backup target configuration and restore testing are still pending.

**Follow-up hardening required before production secrets or external access:**
- Configure Vault listener TLS using certificates trusted by all intended clients and Raft peers. cert-manager is not part of this plan.
- Ensure certificate SANs cover the Vault Service and peer DNS names actually used by clients and Raft.
- Keep private keys, CA private key, root token, and unseal material out of Git.
- Configure and verify audit logging, monitoring, and resource requests/limits.
- Configure encrypted off-cluster Raft snapshots and complete a restore test.
- Configure PROD Kubernetes auth, least-privilege policies, and the dedicated PROD ESO role only after TLS trust is established.

The DEV config/dev/vault-values.yaml remains a one-replica lab configuration and is not the PROD configuration. Do not copy DEV Vault data, credentials, or initialization material into PROD.

## 13. Stage 9: install ESO and connect it to PROD Vault

Install External Secrets Operator using the PROD-pinned chart version in `versions.env` (`PROD_EXTERNAL_SECRETS_CHART_VERSION=2.15.0`), selected from the DEV-tested release. Review compatibility before installation. The PROD Helm values and namespaced TokenRequest RBAC baseline are in `config/prod/external-secrets/`. Install and apply them:

```bash
helm repo add external-secrets https://charts.external-secrets.io
helm repo update

helm upgrade --install external-secrets \\
  external-secrets/external-secrets \\
  --namespace external-secrets \\
  --create-namespace \\
  --version "${PROD_EXTERNAL_SECRETS_CHART_VERSION}" \\
  --values config/prod/external-secrets/values.yaml \\
  --wait \\
  --timeout 5m

kubectl apply -f config/prod/external-secrets/tokenrequest-rbac.yaml
```

Configure the controller ServiceAccount TokenRequest permissions and Vault TokenReview permissions according to the selected authentication design.

Create a PROD ClusterSecretStore pointing only to the PROD Vault TLS endpoint, PROD KV v2 mount, PROD Kubernetes auth mount, PROD role, PROD ESO ServiceAccount, and audience. Configure CA trust explicitly; do not use the DEV HTTP endpoint.

Wait for `ClusterSecretStore` Ready=True. Then perform a temporary end-to-end test using a non-sensitive value and a dedicated test namespace. Verify the generated Kubernetes Secret by checking its metadata and key names only, not printing its values. Remove the temporary ExternalSecret, generated Secret, and Vault test entry afterwards.

The DEV resource names (such as `vault-backend` and `eso-role`) may be reused inside the separate PROD cluster, but all referenced Vault identities and endpoints must belong to PROD.

## 14. Stage 10: install Argo CD

**Installation verified (2026-12-11):** Argo CD v3.6.3 was installed in the PROD cluster using the tracked Kustomize configuration in `config/prod/argocd/`. All seven Pods are Running and Ready (1/1). All six Deployments are Available (1/1), and the `argocd-application-controller` StatefulSet is Ready (1/1). The three Argo CD CRDs (`applications.argoproj.io`, `applicationsets.argoproj.io`, and `appprojects.argoproj.io`) are installed. All Argo CD Services are ClusterIP; `argocd-server` is available internally on ports 80 and 443 and has no external IP. No Argo CD repository or Application has been configured. The infrastructure repository `mujeebllc/k8s-infrastructure` is not and must not be registered as an Argo CD source.

The installation was performed with:

```bash
kubectl apply -f config/prod/argocd/namespace.yaml
kubectl apply --server-side --force-conflicts -k config/prod/argocd
kubectl wait -n argocd --for=condition=Available deployment/argocd-server --timeout=5m
```

The following checks confirmed workload readiness, internal-only Services, and CRD installation:

```bash
kubectl get deployments,statefulsets -n argocd
kubectl get services -n argocd
kubectl get crds | grep argoproj.io
```

Keep the API/UI private by default. TLS/access-control hardening, RBAC review, and admin credential rotation remain outstanding. Configure application GitOps sources only when separately approved. No application repository needs to be connected as part of this infrastructure installation.

## Third PROD build execution record (2026-12-16 to 2026-12-17)

The current status above summarizes the third build. Detailed execution notes and outstanding gates are maintained in the [dated PROD rebuild plan](../operations/prod-rebuild-plan-2026-12-16.md), including the distinction between verified component installation and unperformed acceptance tests.

The following are the current rebuilt-cluster observations, not historical 2026-12-11 results:

| Stage | Rebuilt PROD result | Remaining qualification |
|---|---|---|
| Node bootstrap and Kubernetes | All three nodes passed repository validation; Kubernetes v1.37.4 and containerd 2.4.2; all nodes Ready | Single control-plane topology; no control-plane HA |
| Calico | v3.33.1; Tigera components Available; pool `172.21.0.0/16` | Continue monitoring control-plane stability |
| MetalLB | v0.16.2; controller and three speakers Running; PROD pool applied | No new external client reachability claim recorded for this rebuild |
| Longhorn | v1.13.0; all three node disks Ready/schedulable; default StorageClass verified | No PVC test by operator choice; backup/restore not verified |
| Gateway API / Envoy Gateway | v1.10.0; CRDs present; GatewayClass Accepted; Gateway Programmed at `10.11.119.246` | HTTP-only; DNS/TLS, route restrictions, and application routing pending |
| Vault | Chart 0.35.0 / Vault 2.2.2; three Raft voters, one leader/two followers; all initialized and unsealed | Internal HTTP; TLS, audit, backup, and restore hardening pending |
| ESO | 2.15.0; CRDs present; ClusterSecretStore `vault-backend` Valid/Ready | No end-to-end synchronization test by operator choice; internal HTTP |
| Argo CD | v3.6.3; all seven observed Pods Running/Ready (1/1), zero restarts | All six Deployments Available 1/1; application-controller StatefulSet Ready 1/1; all nine Services ClusterIP with no external IP; no repositories or Applications configured |

Do not infer that a component has passed application-level or data-persistence testing merely because its Pods are Running or its controller reports Available. The explicit no-test decisions for Longhorn PVC testing and ESO synchronization remain in force.

## 15. Final acceptance checklist

- [ ] All three PROD nodes have the expected hostnames and static IPs.
- [ ] Node, Pod, and Service CIDRs have been checked against all routed/VPN networks.
- [ ] kubeadm initialized with Pod CIDR `172.21.0.0/16` and Service CIDR `10.112.0.0/12`.
- [ ] Calico v3.33.1 pool is `172.21.0.0/16`; all nodes Ready.
- [ ] CoreDNS, API server readiness, Pod networking, and Service networking verified.
- [ ] PROD-only MetalLB pool reserved, applied, and tested.
- [ ] Longhorn disks, replicas, PVC recovery, backup, and restore tested.
- [ ] Gateway API and Envoy Gateway healthy; production TLS and routing validated.
- [ ] Vault TLS, availability, audit, snapshot, and restore procedures verified.
- [ ] ESO authenticates to PROD Vault and a temporary synchronization test passes.
- [ ] Argo CD healthy, private, secured, and admin credential rotated.
- [ ] No DEV credentials, certificates, tokens, kubeconfigs, or Vault data reused.
- [ ] No unintended Argo CD repository or Application configured.
- [ ] Actual outputs and deviations recorded in the repository.

## 16. Repository update rule

Keep each PROD stage marked planned until it has actually been run and verified. After a stage succeeds, update this guide and the relevant PROD configuration/documentation with the observed version, state, and validation result. Never record secret values or generated credentials.
