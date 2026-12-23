# cert-manager (DEV)

## Purpose

cert-manager manages Kubernetes TLS certificates and their lifecycle. The initial use in this infrastructure is to provide certificates for TLS termination at the DEV Envoy Gateway.

This is a DEV-only compatibility evaluation. It is not yet approved for PROD.

## Compatibility decision

The DEV cluster runs Kubernetes v1.37.4. The selected cert-manager chart is pinned in `versions.env` as `CERT_MANAGER_CHART_VERSION`.

The upstream cert-manager compatibility table does not currently list Kubernetes 1.37 as a supported and tested version for the selected release. An individual lab report describes a successful cert-manager v1.21.3 installation on Kubernetes 1.37.2, but that is not an upstream compatibility guarantee.

Therefore:

- Install only in DEV during this evaluation.
- Treat successful installation as preliminary evidence, not production approval.
- Validate certificate issuance, TLS Secret creation, Envoy Gateway TLS termination, and renewal before considering promotion.
- Do not install in PROD until DEV validation is complete and the compatibility risk is explicitly accepted.

## Configuration

- Helm values: `config/dev/cert-manager/values.yaml`.
- Issuer and root CA resources: `config/dev/cert-manager/issuers.yaml`.
- Chart version: `CERT_MANAGER_CHART_VERSION` in the repository-root `versions.env`.

The chart manages its CRDs through Helm with `crds.enabled: true`. Do not separately apply cert-manager CRD manifests.

## Install in DEV

Run from the repository root on a machine with Helm 3 and a kubeconfig for DEV.

First, confirm the selected context and cluster:

```bash
kubectl config current-context
kubectl get nodes -o wide
```

Load the pinned chart version:

```bash
source versions.env
printf 'cert-manager chart: %s\n' "$CERT_MANAGER_CHART_VERSION"
```

Confirm that the displayed version matches the version committed in this repository. Then install:

```bash
helm upgrade --install cert-manager \
  oci://quay.io/jetstack/charts/cert-manager \
  --version "$CERT_MANAGER_CHART_VERSION" \
  --namespace cert-manager \
  --create-namespace \
  --values config/dev/cert-manager/values.yaml \
  --wait \
  --timeout 5m
```

This command is the documented installation procedure. Do not install from an unpinned tag or by applying remote manifests directly.

## Bootstrap the DEV CA

Apply the committed issuer configuration only after cert-manager is installed and its deployments are Available:

```bash
kubectl apply -f config/dev/cert-manager/issuers.yaml
```

The manifest creates these resources in order:

1. `ClusterIssuer/selfsigned-bootstrap`: bootstrap signer used only to issue the root CA certificate.
2. `Certificate/dev-root-ca` in namespace `cert-manager`: creates the root CA certificate and private key in Secret `dev-root-ca`.
3. `ClusterIssuer/dev-ca`: uses that Secret as its CA signing identity for subsequent DEV certificates.

The CA Secret is intentionally generated in-cluster. Do not export it into Git, commit it, or copy its private key into application repositories. The root certificate is a trust anchor; clients that need to trust certificates issued by `dev-ca` must receive the public root certificate through a deliberate trust-distribution process.

Verify bootstrap completion:

```bash
kubectl get clusterissuer selfsigned-bootstrap dev-ca
kubectl get certificate dev-root-ca -n cert-manager
kubectl describe certificate dev-root-ca -n cert-manager
kubectl get secret dev-root-ca -n cert-manager
```

Expected state:

- Both ClusterIssuers show `Ready=True`.
- Certificate `dev-root-ca` shows `Ready=True`.
- Secret `dev-root-ca` exists and contains `tls.crt` and `tls.key`.

Do not proceed to workload certificates unless these conditions are met.

## Verify installation

```bash
helm status cert-manager -n cert-manager
helm list -n cert-manager
kubectl get deployments,pods -n cert-manager -o wide
kubectl get crds | grep cert-manager
```

Wait for all cert-manager deployments to become Available:

```bash
kubectl wait --namespace cert-manager \
  --for=condition=Available deployment \
  --all \
  --timeout=5m
```

Expected deployments include:

- `cert-manager`
- `cert-manager-cainjector`
- `cert-manager-webhook`

The installation is not considered fully validated merely because Helm reports success. Certificate issuance and renewal tests are separate acceptance steps.

## DEV Gateway leaf certificate

The DEV Envoy Gateway terminates TLS for the local observability interfaces. The leaf certificate is defined at `config/dev/cert-manager/gateway-certificate.yaml` and is signed by the existing `dev-ca` ClusterIssuer.

It covers these private-network hostnames:

- `grafana.dev.home.arpa`
- `argocd.dev.home.arpa`

The Certificate creates Secret `dev-observability-tls` in namespace `envoy-gateway-system`, matching the namespace of Gateway `eg`. The generated Secret and private key must remain in-cluster and must never be committed.

After cert-manager and the DEV CA are Ready, apply the leaf certificate:

```bash
kubectl apply -f config/dev/cert-manager/gateway-certificate.yaml
kubectl get certificate dev-observability-tls -n envoy-gateway-system
kubectl describe certificate dev-observability-tls -n envoy-gateway-system
kubectl get secret dev-observability-tls -n envoy-gateway-system
```

Proceed with the Gateway HTTPS listener only after the Certificate reports `Ready=True` and the TLS Secret exists. The public root certificate, not the leaf certificate or its private key, is the trust anchor to distribute to Windows and Linux clients. Client-side trust installation is a separate operation.

## Acceptance criteria

Before cert-manager is considered validated on this Kubernetes version, verify:

1. All cert-manager deployments become Available.
2. The cert-manager CRDs are registered and established.
3. Both bootstrap and CA ClusterIssuers reach Ready.
4. The root CA Certificate reaches Ready and creates its TLS Secret.
5. A test leaf Certificate reaches Ready and creates its TLS Secret.
6. Envoy Gateway successfully serves HTTPS using the intended Secret.
7. Certificate renewal is demonstrated or its renewal behavior is otherwise verified.

Record actual command output and dates here after testing. Do not mark these criteria complete before observing the results.

## Scope boundaries

- This stage does not change the existing Envoy Gateway HTTP listener.
- This stage does not configure Vault TLS or change the current Vault/ESO transport decision.
- No ACME account, DNS credentials, or private keys are committed.
- No cert-manager resources are deployed to PROD by this configuration.
- This repository remains an infrastructure configuration and operations record, not an Argo CD application source.
