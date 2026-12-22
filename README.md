# Kubernetes Infrastructure

Infrastructure configuration and implementation records for two kubeadm-based Kubernetes clusters:

- Development (DEV)
- Production (PROD)

This repository documents the infrastructure configuration, commands, verification, and operational decisions. It is not a GitOps deployment repository and must not be connected to Argo CD as an application source.

## Supported Environment

| Component | Configuration |
|---|---|
| Operating system | Ubuntu 22.04 / 24.04 LTS |
| Architecture | amd64 / arm64 |
| Kubernetes installation | kubeadm |
| Container runtime | containerd |
| CNI | Calico |
| Load balancer | MetalLB |
| Persistent storage | Longhorn |
| Traffic management | Gateway API |
| Gateway implementation | Envoy Gateway |

## Repository Structure

~~~text
k8s-infrastructure/
├── README.md
├── versions.env
├── config/
│   ├── dev/
│   │   ├── argocd/
│   │   ├── external-secrets/
│   │   └── monitoring/
│   └── prod/
│       ├── argocd/
│       ├── external-secrets/
│       ├── monitoring/
│       ├── cluster.env.example
│       └── nodes.env.example
├── docs/
│   └── platform/
│       ├── argo-rollouts.md
│       ├── monitoring.md
│       ├── dev-to-prod-runbook.md
│       └── prod-cluster-build.md
└── scripts/
    ├── common/
    ├── dev/
    └── prod/
~~~

## Node Bootstrap

Run the appropriate command on each VM after confirming its hostname, static IP, DNS and network configuration.

DEV:

~~~bash
sudo bash scripts/dev/setup-node.sh
~~~

PROD:

~~~bash
sudo bash scripts/prod/setup-node.sh
~~~

## Validation

~~~bash
sudo bash scripts/common/04-validate-node.sh
~~~

## Environment rollout model

DEV is the reference implementation: infrastructure changes are installed and validated there first. PROD follows the approved DEV architecture and tested procedures, but uses independent cluster resources, addresses, storage, TLS, Vault initialization material, authentication identities, and secret values. DEV success does not by itself constitute production approval.

The third PROD build was executed on 2026-12-16 to 2026-12-17 from the repository baseline. All three nodes are Ready, and the platform installation through Argo CD is recorded in the [PROD cluster build guide](docs/platform/prod-cluster-build.md). This is not final production acceptance: Longhorn PVC/read-write and backup/restore tests were not performed, ESO synchronization was not tested, Vault/ESO use internal HTTP, Gateway DNS/TLS and route restrictions remain pending, Argo CD hardening remains pending, and application workloads have not been restored/accepted. The dated [PROD rebuild plan](docs/operations/prod-rebuild-plan-2026-12-16.md) preserves the execution record and remaining gates. The etcd incident's underlying root cause remains undetermined.

## Confirmed PROD network plan

| Setting | PROD value |
|---|---|
| Control plane | `k8s-prod-master` / `10.11.119.5` |
| Worker 1 | `k8s-prod-w1` / `10.11.119.6` |
| Worker 2 | `k8s-prod-w2` / `10.11.119.7` |
| Node subnet | `10.11.119.0/24` |
| Gateway | `10.11.119.1` |
| API endpoint | `10.11.119.5:6443` |
| Pod CIDR / Calico pool | `172.21.0.0/16` |
| Service CIDR | `10.112.0.0/12` |

The Pod and Service CIDRs are distinct from the DEV ranges (`172.20.0.0/16` and `10.96.0.0/12`). The upstream routed/VPN network overlap review must be confirmed and recorded; the fact that the cluster was built does not prove that all external routed ranges are free of overlap. The PROD MetalLB pool `10.11.119.246-10.11.119.250` is recorded and applied; keep it reserved and do not reuse DEV's `10.11.119.8-10.11.119.12` pool.

## Infrastructure Guides and DEV status

- [DEV cluster topology](docs/architecture/cluster-topology.md).
- [DEV cluster recovery record (2026-12-10)](docs/operations/cluster-recovery-2026-12-10.md): post-outage etcd/API server investigation, observed storage latency, recovery checks, and verified cluster health.
- [PROD etcd/control-plane incident (2026-12-15)](docs/operations/prod-etcd-control-plane-incident-2026-12-15.md): historical incident evidence and investigation; the third PROD build is complete as an operational rebuild, but the original etcd root cause remains undetermined.
- [MetalLB for DEV](docs/networking/metallb.md): deployed; LoadBalancer address allocation tested.
- [Longhorn for DEV](docs/storage/longhorn.md): deployed; all three nodes Ready/schedulable; PVC persistence across Pod recreation verified.
- [Envoy Gateway for DEV](docs/networking/envoy-gateway.md): deployed; Gateway programmed and routing validated.
- [cert-manager for DEV](docs/security/cert-manager.md): v1.21.3 deployed and healthy; DEV self-signed root CA and CA ClusterIssuer configuration is committed for bootstrap validation. Kubernetes 1.37 compatibility remains a DEV-only evaluation and is not approved for PROD.
- [Vault and ESO for DEV](docs/security/vault-eso.md): Vault installed with single-node Raft and Longhorn persistence; initialized and unsealed. ESO chart configuration is committed; all three ESO pods and the chart-managed CRDs were verified present on 2026-12-10. Vault KV v2, Vault/ESO ServiceAccount identities, internal Vault endpoints, Vault TokenReview RBAC, and ESO TokenRequest operation have been verified. Vault Kubernetes auth, the least-privilege ESO policy/role, and ClusterSecretStore are configured. The end-to-end Vault-to-ESO smoke test was completed and its temporary resources were subsequently removed. See the guide for configuration and verification details.
- [Argo CD for DEV](docs/platform/argocd.md): installed from [config/dev/argocd](config/dev/argocd/) using pinned upstream release v3.6.3. All seven Pods were verified Running and Ready on 2026-12-10. The admin password was changed after first login; no Applications or Git repository connections are configured. Argo CD is intended to manage later application deployments, not this infrastructure documentation repository.
- [PROD cluster build guide](docs/platform/prod-cluster-build.md): current third-build record, verified platform installation through Argo CD, and outstanding production-acceptance gates.
- [Argo Rollouts](docs/platform/argo-rollouts.md): v1.11.0 controller installed and verified in DEV; separate PROD installation configuration is committed but not applied.
- [Monitoring](docs/platform/monitoring.md): DEV kube-prometheus-stack deployment verified; PROD deployment recorded with a monitoring-specific Longhorn StorageClass configured for two replicas; Prometheus PVC scheduling recovery remains in progress.

## Deploy Argo CD in DEV

Run from the repository root with the DEV cluster context selected:

~~~bash
kubectl apply -f config/dev/argocd/namespace.yaml

kubectl apply \
  --server-side \
  --force-conflicts \
  -k config/dev/argocd
~~~

The Kustomize configuration references the official Argo CD v3.6.3 installation manifest. The normal installation is used because Argo CD will manage workloads in this same DEV cluster. It installs Argo CD itself; it does not register this repository as an application source.

Verify the installation:

~~~bash
kubectl get pods -n argocd -o wide
kubectl get svc -n argocd
kubectl get crd applications.argoproj.io applicationsets.argoproj.io
~~~

Do not expose the Argo CD API/UI publicly until its access path and TLS configuration have been deliberately configured. The initial admin credential is stored in the argocd-initial-admin-secret Kubernetes Secret; retrieve it only through a secure local terminal and change it after first login. The initial password has been changed in DEV. Never commit either password.

## Deploy ESO in DEV

Run from the repository root with the DEV cluster context selected. The chart version is pinned in `versions.env`, and the Helm values are maintained in `config/dev/external-secrets/values.yaml`.

~~~bash
helm repo add external-secrets https://charts.external-secrets.io
helm repo update

helm upgrade --install external-secrets \
  external-secrets/external-secrets \
  --namespace external-secrets \
  --create-namespace \
  --version 2.15.0 \
  --values config/dev/external-secrets/values.yaml \
  --wait \
  --timeout 5m
~~~

The DEV deployment was verified on 2026-12-10: all three ESO pods were 1/1 Running with zero restarts, and the ESO CRDs were registered. The additional namespaced TokenRequest Role and RoleBinding are defined in [tokenrequest-rbac.yaml](config/dev/external-secrets/tokenrequest-rbac.yaml). The Vault TokenReview binding, ESO policy, and ClusterSecretStore are also maintained as configuration under [config/dev](config/dev/). The temporary smoke-test ExternalSecret manifest has been removed after verification. See [the Vault and ESO guide](docs/security/vault-eso.md) for configuration and verification details.

## Bootstrap Scope

The current scripts:

1. Detect supported Ubuntu versions and CPU architecture.
2. Check required commands and package-repository DNS resolution.
3. Disable swap and persist that setting in /etc/fstab.
4. Configure required kernel modules and networking parameters.
5. Install containerd and configure the systemd cgroup driver.
6. Verify that the containerd CRI plugin is healthy.
7. Install kubelet, kubeadm and kubectl.
8. Hold Kubernetes packages and validate node prerequisites.

The containerd installer backs up an existing /etc/containerd/config.toml before changing its cgroup setting. Review existing custom containerd configuration before running the bootstrap.

## Version Management

- KUBERNETES_MINOR_VERSION selects the Kubernetes apt repository.
- KUBERNETES_PACKAGE_VERSION optionally pins the exact Debian package version for kubelet, kubeadm and kubectl.
- CONTAINERD_PACKAGE_VERSION optionally pins the exact containerd.io package version.
- CALICO_VERSION records the Calico release validated in DEV and used as the PROD baseline.
- Component chart and release versions are recorded in versions.env.
- `KUBE_PROMETHEUS_STACK_CHART_VERSION` pins the kube-prometheus-stack Helm chart used by DEV and the separately prepared PROD monitoring configuration.
- `ARGO_ROLLOUTS_VERSION` pins the Argo Rollouts controller release used by the separate DEV and PROD installation configurations.
- `CERT_MANAGER_CHART_VERSION` pins the cert-manager Helm chart selected for DEV-only compatibility validation; it is not yet a production-approved version.

## Not Yet Implemented

The current scripts do not:

- Initialize or join Kubernetes nodes.
- Install Calico, MetalLB, Longhorn, Envoy Gateway, Vault, ESO, or Argo CD automatically as part of node bootstrap.
- Configure Gateway API routes for application workloads.
- Automate Vault Kubernetes auth, ESO policy/role, ClusterSecretStore, or ESO synchronization as part of node bootstrap. These are separate infrastructure stages documented in the Vault/ESO guide.
- Deploy monitoring and logging automatically as part of node bootstrap (monitoring is installed as a separate infrastructure stage).

Cluster components are installed and managed as separate infrastructure stages. The configuration files and documentation record those stages; they are not automatically applied by the node bootstrap scripts.

## Important Notes

- Existing hostnames and static IP addresses are preserved.
- Review configuration and existing runtime settings before running scripts.
- Bootstrap scripts require root privileges and internet access to the configured package repositories.
- Node validation checks prerequisites only. It does not prove that a Kubernetes cluster is healthy.
- Do not commit credentials, unseal keys, kubeconfigs, bootstrap tokens, or generated secret values.
