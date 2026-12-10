# Vault and External Secrets Operator (DEV)

## Purpose

This stage introduces centralized secret storage and controlled synchronization of secrets into Kubernetes workloads.

The intended flow is:

```text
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
```

Vault is the source of truth. ESO reads only the paths allowed by its Vault policy and creates Kubernetes Secrets for workloads. Applications do not receive Vault root credentials.

## DEV design

| Component | Decision |
|---|---|
| Kubernetes | DEV cluster, v1.37.4 |
| Vault | Single server replica using integrated Raft storage |
| Vault storage | Longhorn PVC, initially 10Gi |
| Vault service | Internal ClusterIP only |
| Vault listener | HTTP inside the cluster for this isolated lab stage; no public Gateway route |
| Secret engine | KV v2 mounted at `secret/` |
| Vault authentication | Kubernetes auth |
| ESO | Dedicated namespace and ServiceAccount |
| ESO-to-Vault access | Vault policy and Kubernetes auth role bound to ESO ServiceAccount |
| Secret delivery | `ClusterSecretStore` and namespaced `ExternalSecret` resources |

This is a DEV learning environment, not a production HA design. A single Raft node provides durable integrated storage but no quorum-based availability. Do not interpret this as a three-node Raft cluster.

## Pinned chart versions

The versions below are selected from upstream releases that document Kubernetes 1.37 compatibility:

- HashiCorp Vault Helm chart: `0.35.0`. Its release notes list Kubernetes 1.37.0 among tested versions.
- External Secrets Operator chart: `2.15.0`. ESO's support matrix lists ESO 2.15 for Kubernetes 1.37.

The Vault chart version and the Vault server application version are separate version numbers. Keep chart versions pinned in `versions.env`.

## Security requirements

- Never commit Vault initialization output, unseal keys, root tokens, generated credentials, or Kubernetes Secret values.
- Save the initialization key shares and initial root token outside the cluster in a secure offline location. Do not put them in shell history, Git, chat, or a ConfigMap.
- Use the root token only for initial administration. Create a narrowly scoped policy and Kubernetes auth role for ESO, then stop using the root token for routine operations.
- Vault remains internal. Do not create a LoadBalancer, NodePort, Gateway, or public DNS record for it.
- HTTP is accepted only for this isolated DEV cluster stage. Before production or exposure beyond the trusted cluster network, configure TLS and review network policies, audit logging, backup, recovery, and auto-unseal.
- Longhorn persistence is not a backup. A separate Vault Raft snapshot and restore procedure is required.

## Deployment stages

1. Install Vault with one Raft server and a Longhorn-backed PVC.
2. Initialize Vault once, securely preserve the unseal shares and root token, then unseal it.
3. Enable KV v2 and Kubernetes authentication.
4. Create a least-privilege Vault policy and Kubernetes auth role for the ESO ServiceAccount.
5. Install ESO with its CRDs.
6. Configure a `ClusterSecretStore` for Vault.
7. Create a test KV secret and an `ExternalSecret`; verify the generated Kubernetes Secret without printing its values.
8. Validate ESO refresh and document recovery/backup boundaries.

## Deployment status

**Planned and version-pinned; not yet installed.** The Envoy Gateway validation namespace has been removed. Vault + ESO is the next DEV infrastructure stage. Record installation and validation results here only after the corresponding commands succeed.
