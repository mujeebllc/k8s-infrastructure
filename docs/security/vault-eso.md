# Vault and External Secrets Operator (DEV)

## Purpose

Vault provides centralized secret storage for the DEV cluster. External Secrets Operator (ESO) authenticates to Vault using Kubernetes workload identity and synchronizes only explicitly permitted secret paths into Kubernetes Secrets.

Intended flow:

~~~text
Vault KV v2
    |
    | Kubernetes auth (ESO ServiceAccount identity)
    v
External Secrets Operator
    |
    | ExternalSecret + ClusterSecretStore
    v
Kubernetes Secret
    |
    v
Application Pod
~~~

Vault is the source of truth. ESO will use a dedicated policy and Kubernetes auth role. Vault administrative credentials and initialization material must never be placed in this repository or in application configuration.

## DEV design

| Component | Configuration |
|---|---|
| Kubernetes | DEV cluster, v1.37.4 |
| Helm chart | HashiCorp Vault 0.35.0 |
| Vault server | 2.2.2 |
| Vault namespace | vault |
| Vault deployment mode | Integrated Raft, one server replica |
| Raft storage | Longhorn PVC, 4Gi, mounted at /vault/data |
| Vault service | Internal Kubernetes service |
| Vault listener | HTTP on port 8200 inside the DEV cluster (tls_disable = 1) |
| Vault UI | Enabled |
| Vault injector | Disabled |
| ESO Helm chart | external-secrets/external-secrets 2.15.0 |
| ESO namespace | external-secrets |
| ESO release | external-secrets |
| ESO CRDs | Managed by the Helm release (installCRDs: true) |
| ESO controller ServiceAccount | `external-secrets` in namespace `external-secrets` |
| ESO supporting ServiceAccounts | `external-secrets-cert-controller`, `external-secrets-webhook` |
| Vault server ServiceAccount | `vault` in namespace `vault` |
| Vault service | `vault.vault.svc` (ClusterIP, port 8200) |
| Vault active service | `vault-active.vault.svc` (ClusterIP, port 8200) |

Vault is a single-node DEV deployment, not a highly available Raft cluster. A single Raft member has no quorum redundancy. Longhorn persistence does not replace Vault snapshots or off-cluster backups.

## Vault Helm configuration

The committed Vault Helm values are in `config/dev/vault-values.yaml`. The important settings are:

- Raft storage enabled with one replica.
- Longhorn-backed 4Gi data volume.
- Vault UI enabled.
- Injector disabled.
- HTTP listener enabled for this isolated DEV lab.

The listener is not configured for TLS. Keep Vault internal to the cluster and do not expose it through MetalLB, Envoy Gateway, NodePort, or public DNS. Before any production use or exposure outside the trusted cluster network, implement TLS and review network policies, audit logging, backups, and recovery.

### Install Vault

The Vault Helm release was installed in namespace `vault` using chart version `0.35.0` and the committed values file:

~~~bash
helm repo add hashicorp https://helm.releases.hashicorp.com
helm repo update

kubectl create namespace vault

helm upgrade --install vault hashicorp/vault \
  --namespace vault \
  --version 0.35.0 \
  --values config/dev/vault-values.yaml
~~~

Do not rerun an install blindly against an existing release. Use `helm status vault -n vault` and `helm get values vault -n vault` to inspect it first.

## External Secrets Operator configuration

The committed ESO Helm values are in `config/dev/external-secrets/values.yaml`. The chart version is pinned in `versions.env` as `EXTERNAL_SECRETS_CHART_VERSION="2.15.0"`.

The values explicitly enable Helm-managed CRDs. Other chart settings retain the chart defaults. The controller's generated ServiceAccount and chart-managed RBAC are created by the chart. The additional namespaced TokenRequest permission required for Vault Kubernetes authentication is defined in `config/dev/external-secrets/tokenrequest-rbac.yaml`. It grants only `create` on `serviceaccounts/token` in the `external-secrets` namespace to the ESO controller ServiceAccount.

### Install or reconcile ESO

Run from the repository root with the DEV cluster context selected:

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

This command is safe to use as an install-or-reconcile operation for the named Helm release. It installs the ESO controller and its chart-managed CRDs. It does not configure Vault authentication or create any ExternalSecret resources.

### Verified deployment state (2026-12-10)

The user-provided cluster output confirmed these three ESO workloads were all `1/1 Running`, with zero restarts:

| Pod | Node | Pod IP |
|---|---|---|
| external-secrets-68c5b95f44-z55nt | k8s-dev-w1 | 172.20.24.118 |
| external-secrets-cert-controller-5c986cfd69-bwcdr | k8s-dev-w2 | 172.20.241.247 |
| external-secrets-webhook-74f5789fdc-96f7k | k8s-dev-w1 | 172.20.24.117 |

The output also confirmed the ESO CRDs were registered, including `externalsecrets.external-secrets.io`, `clustersecretstores.external-secrets.io`, and `clusterexternalsecrets.external-secrets.io`, along with generator CRDs.

The subsequent ServiceAccount and service inspection confirmed the ESO controller ServiceAccount is `external-secrets`, the Vault server ServiceAccount is `vault`, and the Vault services `vault` and `vault-active` are internal ClusterIP services on port 8200. The ESO controller, certificate controller, and webhook Deployments were each reported 1/1 available. Helm release status was not included in the supplied output.

### Grant ESO TokenRequest permission

The inspected cluster permissions showed that the ESO controller ServiceAccount could not create TokenRequest subresources. The required least-privilege Role and RoleBinding are maintained in `config/dev/external-secrets/tokenrequest-rbac.yaml`.

Apply from the repository root after confirming the DEV context:

~~~bash
kubectl apply -f config/dev/external-secrets/tokenrequest-rbac.yaml
~~~

Verify the exact permission:

~~~bash
kubectl auth can-i create serviceaccounts/token \
  --as=system:serviceaccount:external-secrets:external-secrets \
  -n external-secrets
~~~

Expected result: `yes`. This permission allows ESO to request short-lived tokens for the configured Vault audience. It does not grant ESO general Kubernetes Secret access beyond its existing controller permissions.

### Verify ESO

~~~bash
helm status external-secrets -n external-secrets
helm list -n external-secrets
kubectl get pods -n external-secrets -o wide
kubectl get serviceaccounts -n external-secrets
kubectl get crds | grep external-secrets
~~~

## Vault initialization and unseal

Vault was initialized on 2026-12-10 using Shamir key shares:

~~~bash
kubectl exec -n vault vault-0 -- \
  vault operator init -key-shares=5 -key-threshold=3
~~~

This generated five unseal key shares with a threshold of three. The initialization output was saved securely outside the cluster. It is intentionally not recorded here.

The Vault server was subsequently unsealed using the required key shares. The observed status confirmed:

- Initialized: true
- Sealed: false
- Total key shares: 5
- Unseal threshold: 3
- Storage: integrated Raft
- HA mode: active on the single Raft member

Never rerun `vault operator init` on this initialized server. Never commit or paste initialization output, unseal keys, administrative tokens, generated credentials, or Kubernetes Secret values.

## Vault and ESO integration sequence

The following work remains separate from installing the ESO controller:

1. Verify that the KV v2 secrets engine is enabled at `secret/`.
2. Inspect the Vault pod's actual ServiceAccount and the in-cluster Vault service.
3. Grant the Vault server ServiceAccount the minimum TokenReview permission required for Kubernetes auth.
4. Enable Vault Kubernetes authentication and configure it to use the in-cluster Kubernetes API and Vault server ServiceAccount identity for TokenReview.
5. Create a least-privilege Vault policy for the intended application secret paths.
6. Create a Vault Kubernetes auth role bound to the ESO ServiceAccount in namespace `external-secrets`, with the Vault audience.
7. Configure a `ClusterSecretStore` for the internal Vault service.
8. Create a test KV v2 secret and `ExternalSecret`; verify synchronization without printing secret values.
9. Document and test a Vault Raft snapshot and restore procedure.

Do not mark these steps complete until their commands and validation succeed. Do not use a static Vault token for ESO.

## Validation

Vault workload and storage checks:

~~~bash
kubectl get pods -n vault -o wide
kubectl get pvc -n vault
kubectl get svc -n vault
kubectl exec -n vault vault-0 -- vault status
~~~

ESO checks:

~~~bash
helm status external-secrets -n external-secrets
kubectl get pods -n external-secrets -o wide
kubectl get serviceaccounts -n external-secrets
kubectl get crds | grep external-secrets
~~~

Previously observed Vault state after initialization and unseal:

- vault-0: 1/1 Running.
- Vault PVC: Bound, 4Gi, Longhorn storage class.
- Vault service: internal to the cluster.
- Vault status: initialized and unsealed.
- Raft: one active server.

The PVC was attached to `k8s-dev-w2` at the time of validation. This is an observed placement, not a scheduling guarantee.

## Operational and security notes

- Keep Vault initialization material and administrative credentials outside Git and Kubernetes manifests.
- Do not use an administrative token for ESO. ESO must authenticate through Kubernetes auth and a narrowly scoped policy.
- Do not put Vault credentials in ConfigMaps, Helm values committed to Git, or application images.
- The Vault listener currently uses HTTP only inside the isolated DEV cluster. This is not an acceptable production security posture.
- Longhorn replication and persistence are not backups. Define and test Vault snapshot export and restore separately.
- This repository is an infrastructure record. It is not an Argo CD source and must not be registered as an Argo CD application repository.
