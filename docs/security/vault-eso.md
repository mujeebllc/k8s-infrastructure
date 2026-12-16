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

The direct TokenRequest API test succeeded when run with the ESO ServiceAccount identity and groups, requesting audience `vault`. The separate `kubectl auth can-i` check continued to report `no`, so the direct TokenRequest test is the confirmed functional result. Do not interpret the standalone `can-i` result as proof that token issuance is blocked.

~~~bash
kubectl create token external-secrets \
  -n external-secrets \
  --audience=vault \
  --duration=10m \
  --as=system:serviceaccount:external-secrets:external-secrets \
  --as-group=system:serviceaccounts \
  --as-group=system:serviceaccounts:external-secrets \
  --as-group=system:authenticated \
  >/dev/null && echo "TokenRequest succeeded"
~~~

The command discards the token output. Do not print or store the returned JWT.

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

## Vault Kubernetes authentication and ESO store

### Configured ClusterSecretStore: `vault-backend`

The applied `ClusterSecretStore` is named `vault-backend` and is cluster-scoped (it is not namespaced). Its committed manifest is `config/dev/external-secrets/vault-clustersecretstore.yaml`. The configured provider settings are:

| Setting | Configured value |
|---|---|
| Store kind/name | `ClusterSecretStore/vault-backend` |
| Vault server | `http://vault.vault.svc:8200` (internal Vault service) |
| KV mount | `secret` |
| KV version | `v2` |
| Vault Kubernetes auth mount | `kubernetes` |
| Vault auth role | `eso-role` |
| Referenced ServiceAccount | `external-secrets` in namespace `external-secrets` |
| Requested token audience | `vault` |

ESO uses the `serviceAccountRef` to request a short-lived Kubernetes ServiceAccount token with audience `vault`. Vault validates that identity through Kubernetes auth. The Vault role restricts authentication to the `external-secrets` ServiceAccount in the `external-secrets` namespace. No static Vault token is configured in the store.

The store was applied and its readiness check returned `Valid`, `ReadWrite`, and `Ready=True`. This confirms the store/provider connection. It does not mean an application secret has been configured or synchronized.

### Committed configuration

The following non-secret configuration is committed and applied where noted:

- `config/dev/vault-tokenreview-rbac.yaml`: binds the Vault server ServiceAccount to the built-in `system:auth-delegator` ClusterRole.
- `config/dev/vault-eso-policy.hcl`: least-privilege read policy limited to `secret/data/eso-demo/*`.
- `config/dev/external-secrets/vault-clustersecretstore.yaml`: ClusterSecretStore using the internal Vault service, KV v2, Kubernetes auth, and a short-lived token for audience `vault`.
- `config/dev/external-secrets/tokenrequest-rbac.yaml`: namespaced TokenRequest Role and RoleBinding for ESO.

### Confirmed configuration and integration (2026-12-10)

- Vault is initialized, unsealed, and active.
- KV v2 is enabled at `secret/` (confirmed by `vault secrets list -detailed`, with `version:2`).
- Vault's ServiceAccount is `vault` in namespace `vault`.
- ESO's controller ServiceAccount is `external-secrets` in namespace `external-secrets`.
- Vault's projected ServiceAccount token and Kubernetes CA are mounted in the Vault pod.
- Vault's Kubernetes API endpoint is available in the pod as `https://10.96.0.1:443`.
- The `vault-server-binding` ClusterRoleBinding grants Vault's ServiceAccount `system:auth-delegator`.
- The actual TokenRequest test for ESO, requesting audience `vault`, succeeded. A separate `kubectl auth can-i` check reported `no`; the successful direct API test is the functional verification.
- Vault Kubernetes auth is enabled at `kubernetes/` and configured against `https://10.96.0.1:443` using Vault's mounted ServiceAccount token and CA.

### Configure Vault

From the repository root, first apply the committed Vault TokenReview binding. It is declarative and idempotent:

~~~bash
kubectl apply -f config/dev/vault-tokenreview-rbac.yaml
~~~

Copy the committed policy into the Vault pod, then open one interactive shell. The copied file contains policy text only, never credentials:

~~~bash
kubectl cp config/dev/vault-eso-policy.hcl vault/vault-0:/tmp/eso-read.hcl
kubectl exec -it -n vault vault-0 -- sh
~~~

Inside that same Vault shell, authenticate interactively with an administrative Vault token. Never put the token in a command, shell history, or repository. Then enable Kubernetes auth if absent, configure the in-cluster API endpoint, install the policy, create the ESO role, and add a harmless test value:

~~~bash
export VAULT_ADDR=http://127.0.0.1:8200
vault login

if ! vault auth list -format=json | grep -q 'kubernetes/'; then
  vault auth enable kubernetes
fi

vault write auth/kubernetes/config \
  kubernetes_host="https://$KUBERNETES_SERVICE_HOST:$KUBERNETES_SERVICE_PORT"

vault policy write eso-read /tmp/eso-read.hcl

vault write auth/kubernetes/role/eso-role \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  audience=vault \
  policies=eso-read \
  ttl=1h

exit
~~~

The Kubernetes auth configuration deliberately omits `token_reviewer_jwt` and `kubernetes_ca_cert`, so Vault uses its own mounted ServiceAccount token and CA. This requires the Vault ServiceAccount's TokenReview permission. The role is restricted to the ESO ServiceAccount in the `external-secrets` namespace and requires the `vault` audience.

### Verified end-to-end integration (2026-12-10)

The user-provided command output confirmed successful completion:

- Vault Kubernetes auth enabled at `kubernetes/`.
- Vault Kubernetes auth configured with the in-cluster Kubernetes API endpoint.
- Vault policy `eso-read` uploaded successfully.
- Vault Kubernetes auth role `eso-role` created, bound to ServiceAccount `external-secrets` in namespace `external-secrets`, audience `vault`, TTL 1h.
- At the time of the original verification, a temporary test value was read from KV v2 and synchronized to Kubernetes.
- `ClusterSecretStore/vault-backend` reached `Valid`, `Ready=True`.
- The temporary test `ExternalSecret` reached `SecretSynced`, `Ready=True`.
- Its target Kubernetes Secret was created successfully in namespace `external-secrets`.

This verified the end-to-end path from Vault KV v2 through Vault Kubernetes authentication and ESO synchronization into a Kubernetes Secret. The temporary smoke-test ExternalSecret, generated Kubernetes Secret, and Vault test KV entry were subsequently removed. The smoke-test manifest is no longer maintained in this repository. Secret values were not displayed during verification.

Do not use a static Vault token for ESO.

## Validation

The Vault-to-ESO smoke test was completed and its temporary resources were removed. The following checks validate the persistent Vault and ESO components.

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


### DEV storage I/O incident and Vault recovery (2026-12-16)

**Status: Vault recovered, unsealed, and running on `k8s-dev-master`.** The placement is an operational safeguard following the storage incident, not a permanent HA or failover design.

#### Observed failure

- The `k8s-dev-w2` kernel reported SCSI medium errors and unrecovered write errors on its Longhorn-backed block device.
- EXT4 reported journal and metadata write failures and remounted the affected filesystem read-only.
- Vault then failed to open its integrated Raft Bolt database because `/vault/data` was on a read-only filesystem.
- The DEV control plane, including etcd/API availability, also experienced disruption during the same storage I/O incident and subsequently recovered. This is recorded as correlated impact; it does not by itself establish etcd data corruption.

#### Recovery performed

1. Scaled the Vault StatefulSet to zero and confirmed the Longhorn volume was detached with its engine and replicas stopped.
2. Used a temporary Longhorn `VolumeAttachment` ticket to attach the existing PVC volume to `k8s-dev-master`. No PVC or replica was intentionally deleted, and Vault was not reinitialized.
3. Ran a read-only `e2fsck` check. It reported a one-block free-count mismatch.
4. Ran interactive `e2fsck -f`, which recovered the journal and corrected the free-block count.
5. Re-ran `e2fsck -fn`; all five passes completed without reporting filesystem inconsistencies.
6. Removed the temporary manual attachment ticket. Kubernetes CSI then created its own attachment ticket targeting `k8s-dev-master`.
7. Started Vault on the master and completed interactive unseal/login.

#### Scheduling policy

The committed Helm values in `config/dev/vault-values.yaml` pin the Vault server to:

~~~yaml
server:
  nodeSelector:
    kubernetes.io/hostname: k8s-dev-master
~~~

This prevents the single Vault StatefulSet from automatically returning to `k8s-dev-w2` while its storage I/O fault remains unresolved. The master was untainted during recovery so the Vault pod could schedule there. If the control-plane `NoSchedule` taint is restored, add an explicit matching toleration to the Vault Helm values before expecting the pod to schedule; do not remove the node selector as a workaround.

Keep Vault on the master until W2 storage health is independently established. Do not move the PVC back to W2 based only on Longhorn replica state or a `healthy` robustness label. Reconsider placement only after the underlying device and filesystem have been validated and the node has remained free of I/O errors.

This is a single-node Vault Raft deployment. Longhorn's three replicas do not make Vault itself highly available and are not a substitute for Vault snapshots or off-cluster backups. Do not run `vault operator init` against this existing Vault data. Keep unseal shares, root tokens, and secret values outside this repository.


---

# PROD Vault and External Secrets Operator integration

## Scope and separation

This section records the separate PROD implementation. DEV Vault data, initialization material, unseal keys, root token, Kubernetes auth mount, roles, policies, and ESO credentials must not be reused in PROD.

The target flow is:

~~~text
PROD Vault KV v2 (secret/)
        |
        | Kubernetes authentication
        v
PROD External Secrets Operator
        |
        | ClusterSecretStore + ExternalSecret
        v
Kubernetes Secret in the workload namespace
~~~

The PROD Vault listener and ESO connection use internal Kubernetes networking over HTTP, as explicitly accepted by the operator for this environment. This traffic is not encrypted in transit. Vault remains internal and must not be exposed through MetalLB, Envoy Gateway, NodePort, ingress, or public DNS.

## Verified PROD baseline (2026-12-11)

| Component | Verified state |
|---|---|
| Kubernetes | PROD v1.37.4, three nodes |
| Vault Helm chart | 0.35.0 |
| Vault server | 2.2.2 |
| Vault namespace | vault |
| Vault topology | Three-member integrated Raft cluster |
| Vault storage | Three 4Gi Longhorn PVCs |
| Vault listener | Internal HTTP, TLS disabled |
| Vault state | Initialized, unsealed, active on vault-0 |
| Raft membership | vault-0 leader; vault-1 and vault-2 voting followers |
| KV engine | `secret/`, KV v2 enabled |
| ESO chart | external-secrets 2.15.0 |
| ESO namespace | external-secrets |
| ESO workloads | Controller, certificate controller, and webhook running |
| ESO CRDs | Registered, including ClusterSecretStore and ExternalSecret |

The ESO installation confirms the operator is deployed. It does not, by itself, confirm a Vault connection or secret synchronization.

## 1. Enable KV v2

**Status: complete and verified on 2026-12-11.**

The PROD `secret/` mount was enabled as KV v2. The authenticated `vault secrets list -detailed` output showed:

~~~text
Path      Plugin   Options
secret/   kv       map[version:2]
~~~

## 2. Internal HTTP transport decision

**Status: accepted by operator on 2026-12-11.**

PROD Vault uses `tls_disable = 1` and HTTP Raft retry-join addresses in `config/prod/vault/values.yaml`. ESO will connect to the internal active service at `http://vault-active.vault.svc:8200`.

This means Vault API traffic, including authentication material and secret values, is not encrypted in transit. Cluster-internal service exposure limits reachability but does not provide cryptographic confidentiality or server identity verification.

Controls for this accepted trade-off:

- Keep Vault as an internal ClusterIP service.
- Do not expose Vault through MetalLB, Envoy Gateway, NodePort, ingress, or public DNS.
- Limit workload access to Vault using network controls where available.
- Do not reuse this HTTP configuration on an internet-facing or untrusted network.
- Revisit TLS before extending access beyond the trusted cluster environment.

No Vault TLS certificates, TLS Secrets, or TLS listener changes are part of this implementation.

## 3. Configure PROD Kubernetes authentication and ESO authorization

**Status: configured and authentication verified on 2026-12-11.**

The PROD integration uses:

| Setting | Value |
|---|---|
| Vault Kubernetes auth mount | `prod-kubernetes/` |
| Vault policy | `prod-eso-read` |
| Vault role | `eso-role` |
| Bound ServiceAccount | `external-secrets` |
| ServiceAccount namespace | `external-secrets` |
| Token audience | `vault` |
| Token TTL | 1 hour |
| Allowed KV v2 path | `secret/data/prod-eso-demo/*` |

Committed configuration:

- `config/prod/vault/tokenreview-rbac.yaml`: binds the Vault ServiceAccount to `system:auth-delegator`.
- `config/prod/vault/eso-policy.hcl`: read-only policy restricted to the smoke-test prefix.
- `config/prod/external-secrets/tokenrequest-rbac.yaml`: grants ESO's controller ServiceAccount permission to create `serviceaccounts/token` in its own namespace.

The applied Vault auth mount listing confirmed `prod-kubernetes/`. The role readback confirmed the bound ServiceAccount, namespace, `vault` audience, `prod-eso-read` policy, and 1-hour TTL. The policy readback confirmed only `secret/data/prod-eso-demo/*` has read capability.

An actual short-lived ServiceAccount token requested with audience `vault` successfully authenticated to `auth/prod-kubernetes/login`. The resulting Vault token lookup showed:

~~~text
path       auth/prod-kubernetes/login
policies   [default prod-eso-read]
type       service
ttl        59m59s
~~~

This verifies Vault Kubernetes authentication and policy assignment. It does not yet verify ESO's own controller-to-Vault synchronization.

The Vault server ServiceAccount has a `system:auth-delegator` ClusterRoleBinding. The cluster showed both `prod-vault-server-auth-delegator` and `vault-server-binding` bindings; their presence was observed, but duplicate-binding cleanup is not part of this integration step.

The Vault Kubernetes auth configuration uses the in-cluster Kubernetes API endpoint and Vault's own projected ServiceAccount token and CA. No static Vault token is configured in ESO.

## 4. PROD ClusterSecretStore

**Status: applied and verified on 2026-12-11.** The live `ClusterSecretStore/vault-backend` reports `Valid`, `ReadWrite`, and `Ready=True`. Its validated configuration uses `http://vault-active.vault.svc:8200`, KV v2, the `prod-kubernetes` auth mount, role `eso-role`, and the `external-secrets` ServiceAccount with audience `vault`.

The committed manifest is `config/prod/external-secrets/vault-clustersecretstore.yaml`. It configures:

- Internal Vault active service: `http://vault-active.vault.svc:8200`.
- KV mount: `secret`, version `v2`.
- Kubernetes auth mount: `prod-kubernetes`.
- Vault role: `eso-role`.
- ServiceAccount: `external-secrets` in namespace `external-secrets`.
- Requested token audience: `vault`.

Apply from the repository root with the PROD context selected:

~~~bash
kubectl apply -f config/prod/external-secrets/vault-clustersecretstore.yaml
kubectl get clustersecretstore vault-backend
kubectl describe clustersecretstore vault-backend
~~~

The store must report Ready before proceeding to the smoke test. Do not configure a static Vault token or administrative credential in the store.

## 5. End-to-end verification

**Status: successful on 2026-12-11.**

The user applied a temporary ExternalSecret that read the non-sensitive value from `secret/prod-eso-demo/eso-smoke-test-20261211`. The live resource reported:

~~~text
STORETYPE            ClusterSecretStore
STORE                vault-backend
STATUS               SecretSynced
READY                True
~~~

The target Kubernetes Secret was also verified to contain the expected `message` key. Its value was not displayed. This confirms the complete PROD path: ESO requested a ServiceAccount token, Vault Kubernetes auth accepted it, the role's read-only policy authorized the KV v2 read, and ESO synchronized the value into a Kubernetes Secret.

Cleanup is complete. The temporary ExternalSecret and its target Kubernetes Secret both returned `NotFound` after deletion. Vault KV metadata lookup for `prod-eso-demo/eso-smoke-test-20261211` returned `No value found`, confirming the test entry and its stored versions were removed. The temporary smoke-test manifest is absent from this repository.

Do not expand `prod-eso-read` beyond the smoke-test prefix until application secret paths and access requirements are explicitly approved.

## Security and repository rules

- Commit only non-secret manifests, policies, values, and operational documentation.
- Never commit Vault unseal shares, root tokens, Kubernetes bearer tokens, or actual secret values.
- Never use a Vault administrative token for ESO.
- Keep Vault internal. HTTP is an explicitly accepted environment trade-off, not encryption or a production security guarantee.
- The PROD end-to-end smoke test succeeded. Keep the read policy restricted to the dedicated test prefix until application secret paths and access requirements are explicitly approved.
- This repository is an infrastructure record, not an Argo CD application source.

## DEV PostgreSQL workload

### Design

The DEV PostgreSQL workload is maintained separately from the cluster infrastructure components under `config/dev/postgres/`. It is a single-replica StatefulSet using the official PostgreSQL 18.7 image.

| Setting | Configuration |
|---|---|
| Namespace | `database` |
| Workload | StatefulSet `postgres`, one replica |
| Image | `postgres:18.7` |
| PostgreSQL superuser | `postgres` (image default) |
| Credential | Only `POSTGRES_PASSWORD`, sourced from ESO |
| Vault KV v2 path | `secret/dev/postgres` |
| ExternalSecret | `postgres-secret` |
| Kubernetes Secret | `database/postgres-secret` |
| Client Service | `postgres.database.svc:5432` (ClusterIP) |
| Headless Service | `postgres-headless.database.svc:5432` |
| Persistent storage | 10Gi Longhorn PVC, StatefulSet volume claim |
| PostgreSQL 18 data mount | `/var/lib/postgresql` |

The Longhorn StorageClass is configured in `config/dev/longhorn-values.yaml` with three replicas. The PostgreSQL PVC explicitly uses the `longhorn` StorageClass. PostgreSQL 18 uses a versioned data directory under `/var/lib/postgresql`; the volume is mounted at that parent directory to preserve the official image's PostgreSQL 18 layout.

The PostgreSQL superuser password is not stored in Git. Vault KV v2 is the source of truth. The DEV `eso-read` policy permits ESO to read the existing integration-test path and the single PostgreSQL credential path `secret/data/dev/postgres`. It does not grant access to all DEV secrets.

### Repository manifests

- `config/dev/postgres/namespace.yaml`: creates the workload namespace.
- `config/dev/postgres/external-secret.yaml`: synchronizes only `POSTGRES_PASSWORD` from Vault into `database/postgres-secret`.
- `config/dev/postgres/postgres.yaml`: creates the client and headless Services and the PostgreSQL StatefulSet with a Longhorn-backed PVC.

### Provision the Vault value

After updating the Vault `eso-read` policy from `config/dev/vault-eso-policy.hcl`, write the credential to the existing DEV KV v2 mount. Run this from an authenticated Vault CLI session; do not put the actual password in a command argument or repository file:

```bash
read -rsp "PostgreSQL superuser password: " POSTGRES_PASSWORD
echo
vault kv put secret/dev/postgres POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
unset POSTGRES_PASSWORD
```

The policy must be reloaded in Vault after it is changed in Git. The existing Kubernetes auth role `eso-role` already attaches the `eso-read` policy, so the role itself does not need to change.

### Apply and verify

With the DEV Kubernetes context selected, apply the namespace, then the ExternalSecret. Wait until ESO reports the ExternalSecret as Ready before applying the StatefulSet:

```bash
kubectl apply -f config/dev/postgres/namespace.yaml
kubectl apply -f config/dev/postgres/external-secret.yaml
kubectl get externalsecret postgres-secret -n database
kubectl get secret postgres-secret -n database
kubectl apply -f config/dev/postgres/postgres.yaml
```

Verify the workload and persistent volume:

```bash
kubectl get pods,pvc,svc -n database
kubectl exec -n database postgres-0 -- psql -U postgres -d postgres -c "SELECT version();"
```

The official image consumes `POSTGRES_PASSWORD` only during initialization of an empty data directory. Updating the Vault value and synchronized Kubernetes Secret does not rotate the password inside an already-initialized PostgreSQL data directory. Password rotation must also be performed in PostgreSQL.

This repository change defines the desired DEV configuration. Applying these manifests and updating the live Vault policy/value are separate operational actions.
