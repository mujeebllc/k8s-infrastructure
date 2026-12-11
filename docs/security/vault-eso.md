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


---

# PROD Vault and External Secrets Operator integration

## Scope and separation

This section records the separate PROD implementation. The DEV configuration above is a reference only. Do not reuse DEV Vault data, initialization material, unseal keys, root token, Kubernetes auth mount, roles, policies, certificates, or ESO credentials in PROD.

The target flow is:

~~~text
PROD Vault KV v2 (secret/)
        |
        | Kubernetes authentication over TLS
        v
PROD External Secrets Operator
        |
        | ClusterSecretStore + ExternalSecret
        v
Kubernetes Secret in the workload namespace
~~~

The PROD Vault listener must use TLS with a trusted internal CA before ESO is connected. The temporary HTTP listener is bootstrap-only. Vault must remain internal; do not expose its API through MetalLB or Envoy Gateway.

## Verified PROD baseline (2026-12-11)

| Component | Verified state |
|---|---|
| Kubernetes | PROD v1.37.4, three nodes |
| Vault Helm chart | 0.35.0 |
| Vault server | 2.2.2 |
| Vault namespace | vault |
| Vault topology | Three-member integrated Raft cluster |
| Vault storage | Three 4Gi Longhorn PVCs |
| Vault listener | Temporary internal HTTP, TLS not configured |
| Vault state | Initialized, unsealed, active on vault-0 |
| Raft membership | vault-0 leader; vault-1 and vault-2 voting followers |
| ESO chart | external-secrets 2.15.0 |
| ESO namespace | external-secrets |
| ESO controller | Running |
| ESO certificate controller | Running |
| ESO webhook | Running |
| ESO CRDs | Registered, including ClusterSecretStore and ExternalSecret |

The Vault status command on vault-0 reported initialized=true, sealed=false, HA enabled, and Raft committed/applied index 84. The Raft peer list confirmed three voting members: vault-0 (leader), vault-1 (follower), and vault-2 (follower).

The ESO installation output on 2026-12-11 showed all three Pods 1/1 Running with zero restarts. The ESO CRDs were registered. This confirms ESO installation only; it does not confirm a Vault connection or secret synchronization.

### Initial PROD secrets-engine inspection

The authenticated `vault secrets list -detailed` output on vault-0 showed only these mounts:

- `agent-registry/`
- `cubbyhole/`
- `identity/`
- `sys/`

There was no `secret/` mount during the initial inspection. KV v2 was subsequently enabled at `secret/` and verified on 2026-12-11. The verified mount reports type `kv` and option `version:2`.

## PROD implementation progress

### 1. Enable KV v2

**Status: complete and verified on 2026-12-11.**

KV v2 was enabled at the PROD `secret/` mount. The subsequent authenticated `vault secrets list -detailed` output from vault-0 showed:

~~~text
Path      Plugin   Options
secret/   kv       map[version:2]
~~~

This confirms the mount is a KV secrets engine using version 2. The initial inspection had shown no `secret/` mount, so there was no pre-existing engine at that path to replace. No secret values or credentials were included in the verification output.

### 2. Configure Vault TLS

**Status: preparation in progress. No TLS changes have been applied to the running Vault StatefulSet.**

The PROD Vault release uses HashiCorp chart 0.35.0. Its supported server `volumes` and `volumeMounts` settings can mount a Kubernetes Secret into the Vault server container. The server's default StatefulSet update strategy is `OnDelete`, which allows controlled pod-by-pod replacement after the new pod template is installed.

#### 2.1 Take a Raft snapshot before changing listener configuration

The snapshot contains Vault's sensitive stored data and must remain outside Git and outside the repository directory. Run this from the PROD master. Authenticate interactively inside the Vault pod if the CLI does not already have a valid token:

~~~bash
kubectl exec -it -n vault vault-0 -- sh
~~~

Inside the pod shell:

~~~bash
export VAULT_ADDR=http://127.0.0.1:8200
vault login
vault operator raft snapshot save /tmp/prod-vault-pre-tls.snap
exit
~~~

Back on the PROD master, copy the snapshot into a private backup directory and restrict its permissions:

~~~bash
mkdir -p "$HOME/vault-backups"
chmod 700 "$HOME/vault-backups"
kubectl cp vault/vault-0:/tmp/prod-vault-pre-tls.snap "$HOME/vault-backups/prod-vault-pre-tls.snap"
chmod 600 "$HOME/vault-backups/prod-vault-pre-tls.snap"
ls -lh "$HOME/vault-backups/prod-vault-pre-tls.snap"
~~~

Do not continue with the TLS rollout until the snapshot file exists on the PROD master. Do not commit, upload, or paste the snapshot.

#### 2.2 Inspect the actual Vault service and advertised addresses

Before issuing certificates, capture the service DNS names and the addresses configured in the running StatefulSet. These outputs contain no credentials:

~~~bash
kubectl get svc -n vault -o wide
kubectl get pods -n vault -o wide
kubectl get sts vault -n vault -o yaml | grep -n -A4 -B2 -E 'VAULT_API_ADDR|VAULT_CLUSTER_ADDR|api_addr|cluster_addr|retry_join'
~~~

Use the actual advertised API and cluster addresses when building certificate SANs. Do not assume the Kubernetes cluster domain or pod IPs. The certificate must validate the names Vault actually uses for API access, Raft retry-join, and inter-node cluster traffic.

#### 2.3 TLS implementation design

The TLS Secret will be named `vault-tls` in namespace `vault`, with these keys:

- `tls.crt`: Vault server certificate, including the issuing CA chain as required.
- `tls.key`: Vault server private key.
- `ca.crt`: public internal CA certificate used by Vault CLI and in-cluster clients to validate the server certificate.

Generate the CA private key and Vault server private key on a secured administration host, not in the repository. Keep both private keys outside Git. Create the Kubernetes Secret from those local files only after the certificate SAN list has been checked against the live addresses.

The Helm values change will use the chart's supported `server.volumes` and `server.volumeMounts` fields to mount `vault-tls` read-only. Vault's listener will set `tls_disable = 0`, use the mounted `tls.crt` and `tls.key`, and use the CA bundle for outbound TLS verification through `VAULT_CACERT`. Raft retry-join URLs will be changed to HTTPS and use certificate-covered DNS names.

Do not set `tls_client_ca_file` unless mutual TLS client-certificate authentication is intentionally required. Server-side CA trust for Vault's outbound HTTPS connections is configured separately.

#### 2.4 Controlled rollout and verification

The Vault Helm chart's server StatefulSet uses an `OnDelete` update strategy by default. After the TLS Secret exists and the chart values have been rendered and reviewed:

1. Render the chart with `helm template` and inspect the resulting StatefulSet before applying.
2. Apply the Helm values change without deleting or recreating any PVC.
3. Replace one Vault pod at a time, waiting for it to become Ready and unsealed before moving to the next member.
4. Verify the Raft peer list after each replacement and retain at least two healthy voting members.
5. Verify HTTPS certificate validation from an in-cluster client using `ca.crt`.
6. Confirm all three Vault pods are Ready and unsealed and all three Raft peers are voting members.

Do not run `vault operator init` again. Do not delete or recreate the Vault PVCs. Do not proceed to ESO authentication until the Vault HTTPS endpoint and CA trust have been verified.

### 3. Configure PROD Kubernetes authentication and ESO authorization

**Status: pending.**

The PROD integration will use a dedicated Vault Kubernetes auth mount named `prod-kubernetes`, a dedicated policy named `prod-eso-read`, and a role named `eso-role`. Bind the role only to the PROD ESO controller ServiceAccount `external-secrets` in namespace `external-secrets`, with the intended Vault token audience.

The policy must be read-only and limited to explicitly approved PROD KV v2 paths. KV v2 secret data reads use API paths under `secret/data/`; metadata access, if required, uses `secret/metadata/`. Do not grant broad access to `secret/*` unless the approved application scope requires it.

Configure Vault's Kubernetes auth backend against the PROD API endpoint. Use the Vault server's own projected ServiceAccount token and mounted Kubernetes CA for TokenReview where supported, and grant the Vault ServiceAccount only the required TokenReview permission. Do not copy the DEV auth mount or its credentials.

### 4. Configure ESO ClusterSecretStore

**Status: pending.**

Create a PROD-specific ClusterSecretStore manifest under `config/prod/external-secrets/`. It must use:

- Vault HTTPS service address internal to the PROD cluster.
- KV mount `secret`, version `v2`.
- Kubernetes auth mount `prod-kubernetes`.
- Role `eso-role`.
- PROD ESO ServiceAccount `external-secrets` in namespace `external-secrets`.
- Trusted internal CA certificate.

Do not store a Vault root token or static Vault token in the ClusterSecretStore. Do not point PROD ESO at the DEV Vault service.

### 5. End-to-end verification

**Status: pending.**

After the store reports Ready/Valid:

1. Write a non-sensitive test value to a dedicated test path in PROD KV v2.
2. Apply a temporary ExternalSecret that reads only that path.
3. Verify the ExternalSecret reports Ready and SecretSynced.
4. Verify the target Kubernetes Secret exists without printing its data.
5. Remove the temporary ExternalSecret, target Kubernetes Secret, and test KV entry.
6. Record the exact verified results here.

## Security and repository rules

- Commit only non-secret manifests, policies, values, and operational documentation.
- Never commit CA private keys, Vault TLS private keys, Vault unseal shares, root tokens, Kubernetes bearer tokens, or actual secret values.
- The CA certificate may be distributed to workloads as public trust material, but its private key must remain outside the repository.
- Keep Vault internal and require TLS for ESO.
- Do not claim the integration is complete until the ClusterSecretStore is Ready and an ExternalSecret has successfully synchronized a test value.
- This repository is an infrastructure record, not an Argo CD application source.
