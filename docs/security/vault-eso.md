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

### Committed configuration

The following non-secret configuration is committed:

- `config/dev/vault-tokenreview-rbac.yaml`: binds the Vault server ServiceAccount to the built-in `system:auth-delegator` ClusterRole.
- `config/dev/vault-eso-policy.hcl`: least-privilege read policy limited to `secret/data/eso-demo/*`.
- `config/dev/external-secrets/vault-clustersecretstore.yaml`: ClusterSecretStore using the internal Vault service, KV v2, Kubernetes auth, and a short-lived token for audience `vault`.
- `config/dev/external-secrets/vault-smoke-test.yaml`: test ExternalSecret that reads a dummy `message` property from `eso-demo/smoke-test`.
- `config/dev/external-secrets/tokenrequest-rbac.yaml`: namespaced TokenRequest Role and RoleBinding for ESO.

### Confirmed prerequisites (2026-12-10)

- Vault is initialized, unsealed, and active.
- KV v2 is enabled at `secret/` (confirmed by `vault secrets list -detailed`, with `version:2`).
- Vault's ServiceAccount is `vault` in namespace `vault`.
- ESO's controller ServiceAccount is `external-secrets` in namespace `external-secrets`.
- Vault's projected ServiceAccount token and Kubernetes CA are mounted in the Vault pod.
- Vault's Kubernetes API endpoint is available in the pod as `https://10.96.0.1:443`.
- The `vault-server-binding` ClusterRoleBinding grants Vault's ServiceAccount `system:auth-delegator`.
- The actual TokenRequest test for ESO, requesting audience `vault`, succeeded. A separate `kubectl auth can-i` check reported `no`; the successful direct API test is the functional verification.
- Vault Kubernetes auth is not yet enabled; the current auth list contains only `token/`.

### Configure Vault

From the repository root, first apply the committed Vault TokenReview binding. It is declarative and idempotent:

~~~bash
kubectl apply -f config/dev/vault-tokenreview-rbac.yaml
~~~

Then open a shell in the Vault pod and authenticate interactively with an administrative Vault token. Never put the token in a command, shell history, or repository:

~~~bash
kubectl exec -it -n vault vault-0 -- sh
export VAULT_ADDR=http://127.0.0.1:8200
vault login
~~~

Inside that same Vault shell, enable Kubernetes auth if it is not already enabled, configure the in-cluster API endpoint, install the committed policy from the repository through the control-plane shell in the next step, and create the ESO role:

~~~bash
vault auth enable kubernetes
vault write auth/kubernetes/config \
  kubernetes_host="https://$KUBERNETES_SERVICE_HOST:$KUBERNETES_SERVICE_PORT"
vault write auth/kubernetes/role/eso-role \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  audience=vault \
  policies=eso-read \
  ttl=1h
~~~

If `vault auth enable kubernetes` reports that the mount already exists, do not force-enable it; continue by inspecting and configuring the existing mount. The Kubernetes auth configuration deliberately omits `token_reviewer_jwt` and `kubernetes_ca_cert`, so Vault uses its own mounted ServiceAccount token and CA. This requires the Vault ServiceAccount's TokenReview permission.

In a second control-plane terminal, write the committed policy into Vault. This command assumes the interactive login has stored the Vault CLI token in the Vault pod's home directory:

~~~bash
kubectl exec -i -n vault vault-0 -- sh -c \
  'export VAULT_ADDR=http://127.0.0.1:8200; vault policy write eso-read -' \
  < config/dev/vault-eso-policy.hcl
~~~

If you prefer not to rely on the CLI token file between exec sessions, run `vault policy write eso-read -` inside the authenticated Vault shell and paste the contents of the committed HCL file there. Do not paste any credential into the terminal command itself.

### Configure and test ESO

After the Vault auth method, policy, and role have been configured, apply the committed ClusterSecretStore:

~~~bash
kubectl apply -f config/dev/external-secrets/vault-clustersecretstore.yaml
kubectl get clustersecretstore vault-backend
kubectl describe clustersecretstore vault-backend
~~~

Create a harmless test value in Vault. Run inside the authenticated Vault pod shell:

~~~bash
vault kv put secret/eso-demo/smoke-test message="ESO Vault integration successful"
~~~

Apply the test ExternalSecret:

~~~bash
kubectl apply -f config/dev/external-secrets/vault-smoke-test.yaml
kubectl get externalsecret vault-eso-smoke-test -n external-secrets
kubectl describe externalsecret vault-eso-smoke-test -n external-secrets
kubectl get secret vault-eso-smoke-test -n external-secrets
~~~

Expected validation: the ClusterSecretStore becomes Ready, the ExternalSecret becomes Ready, and the target Kubernetes Secret exists. Do not print the Secret data or its decoded value. The test path is intentionally isolated; replace it with application-specific paths and narrowly scoped policies when integrating an application.

Do not use a static Vault token for ESO.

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
