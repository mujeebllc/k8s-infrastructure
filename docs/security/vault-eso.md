# Vault and External Secrets Operator (DEV)

## Purpose

Vault provides centralized secret storage for the DEV cluster. External Secrets Operator (ESO) will later authenticate to Vault using Kubernetes workload identity and synchronize only explicitly permitted secret paths into Kubernetes Secrets.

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

| Component | Implemented configuration |
|---|---|
| Kubernetes | DEV cluster, v1.37.4 |
| Helm chart | HashiCorp Vault 0.35.0 |
| Vault server | 2.2.2 |
| Namespace | vault |
| Deployment mode | Integrated Raft, one server replica |
| Raft storage | Longhorn PVC, 4Gi, mounted at /vault/data |
| Vault service | Internal Kubernetes service |
| Listener | HTTP on port 8200 inside the DEV cluster (tls_disable = 1) |
| UI | Enabled |
| Injector | Disabled |
| Vault state | Initialized and unsealed; single active Raft node |

This is a single-node DEV deployment, not a highly available Raft cluster. A single Raft member has no quorum redundancy. Longhorn persistence does not replace Vault snapshots or off-cluster backups.

## Helm configuration

The committed Helm values are in config/dev/vault-values.yaml. The important settings are:

- Raft storage enabled with one replica.
- Longhorn-backed 4Gi data volume.
- Vault UI enabled.
- Injector disabled.
- HTTP listener enabled for this isolated DEV lab.

The listener is not configured for TLS. Keep Vault internal to the cluster and do not expose it through MetalLB, Envoy Gateway, NodePort, or public DNS. Before any production use or exposure outside the trusted cluster network, implement TLS and review network policies, audit logging, backups, and recovery.

## Installation reference

The Vault Helm release was installed in namespace vault using chart version 0.35.0 and the committed values file:

~~~bash
helm repo add hashicorp https://helm.releases.hashicorp.com
helm repo update

kubectl create namespace vault

helm install vault hashicorp/vault \
  --namespace vault \
  --version 0.35.0 \
  --values config/dev/vault-values.yaml
~~~

Do not rerun the install command against the existing release. Use helm status vault -n vault and helm get values vault -n vault to inspect it.

## Initialization and unseal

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

Never rerun vault operator init on this initialized server. Never commit or paste initialization output, unseal keys, administrative tokens, generated credentials, or Kubernetes Secret values.

## Validation

The following checks were used to inspect the Vault workload and storage:

~~~bash
kubectl get pods -n vault -o wide
kubectl get pvc -n vault
kubectl get svc -n vault
kubectl exec -n vault vault-0 -- vault status
~~~

Observed deployment state after initialization and unseal:

- vault-0: 1/1 Running.
- Vault PVC: Bound, 4Gi, Longhorn storage class.
- Vault service: internal to the cluster.
- Vault status: initialized and unsealed.
- Raft: one active server.

The PVC was attached to k8s-dev-w2 at the time of validation. This is an observed placement, not a scheduling guarantee.

## Remaining Vault and ESO work

The Vault server is installed, initialized, and unsealed. The following integration steps are not yet recorded as completed:

1. Enable the KV v2 secrets engine at secret/.
2. Enable Vault Kubernetes authentication.
3. Configure the Kubernetes auth method to validate the ESO ServiceAccount identity.
4. Create a least-privilege Vault policy for the intended application secret paths.
5. Create a Vault Kubernetes auth role bound to the ESO ServiceAccount and namespace.
6. Install ESO and its CRDs.
7. Configure a ClusterSecretStore for the internal Vault service.
8. Create a test secret and ExternalSecret; verify synchronization without printing secret values.
9. Document a Vault Raft snapshot and restore procedure.

Do not mark these steps complete until their commands and validation succeed.

## Operational and security notes

- Keep Vault initialization material and administrative credentials outside Git and Kubernetes manifests.
- Do not use an administrative token for ESO. ESO must authenticate through Kubernetes auth and a narrowly scoped policy.
- Do not put Vault credentials in ConfigMaps, Helm values committed to Git, or application images.
- The Vault listener currently uses HTTP only inside the isolated DEV cluster. This is not an acceptable production security posture.
- Longhorn replication and persistence are not backups. Define and test Vault snapshot export and restore separately.
- This repository is an infrastructure record. It is not an Argo CD source and must not be registered as an Argo CD application repository.
