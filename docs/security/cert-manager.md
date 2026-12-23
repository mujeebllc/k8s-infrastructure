# cert-manager (DEV and PROD)

## Purpose

cert-manager manages Kubernetes TLS certificates and their lifecycle. DEV and PROD each use it for TLS termination at their respective Envoy Gateways.

DEV and PROD use separate cert-manager installations, CA keys, ClusterIssuers, and leaf certificates. The chart versions are pinned independently so the existing DEV installation is not changed by the PROD rollout.

## Compatibility decision

The DEV cluster runs Kubernetes v1.37.4. DEV uses `CERT_MANAGER_CHART_VERSION` in `versions.env`. PROD uses `PROD_CERT_MANAGER_CHART_VERSION`.

The upstream compatibility table lists cert-manager 1.22 as tested with Kubernetes 1.37. The PROD chart is pinned to 1.22.0. DEV remains on its existing 1.21.3 pin until a separate DEV upgrade is planned.

Therefore:

- PROD uses cert-manager 1.22.0, which is tested with Kubernetes 1.37.
- DEV remains on its existing 1.21.3 installation; do not upgrade DEV as part of the PROD rollout.
- Validate certificate issuance, TLS Secret creation, Envoy Gateway TLS termination, and renewal independently in each cluster.

## Configuration

- DEV configuration: `config/dev/cert-manager/` and `CERT_MANAGER_CHART_VERSION` in `versions.env`.
- PROD configuration: `config/prod/cert-manager/` and `PROD_CERT_MANAGER_CHART_VERSION` in `versions.env`.
- Each cluster has its own root CA Secret and issuer identity. Never copy CA private keys between clusters.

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

## Install cert-manager in PROD\n\nRun from the repository root on a machine with Helm 3 and a kubeconfig for PROD. Confirm the target before making changes:\n\n```bash\nkubectl config current-context\nkubectl get nodes -o wide\n```\n\nLoad and verify the PROD-specific chart pin:\n\n```bash\nsource versions.env\nprintf 'PROD cert-manager chart: %s\\n' \"$PROD_CERT_MANAGER_CHART_VERSION\"\n```\n\nInstall the pinned chart with the PROD values:\n\n```bash\nhelm upgrade --install cert-manager \\\n  oci://quay.io/jetstack/charts/cert-manager \\\n  --version \"$PROD_CERT_MANAGER_CHART_VERSION\" \\\n  --namespace cert-manager \\\n  --create-namespace \\\n  --values config/prod/cert-manager/values.yaml \\\n  --wait \\\n  --timeout 5m\n```\n\nWait for all deployments and verify the chart version:\n\n```bash\nkubectl wait -n cert-manager --for=condition=Available deployment --all --timeout=5m\nhelm list -n cert-manager\nkubectl get deployments,pods -n cert-manager -o wide\n```\n\nOnly after the deployments are Available, bootstrap the independent PROD CA:\n\n```bash\nkubectl apply -f config/prod/cert-manager/issuers.yaml\nkubectl get clusterissuer selfsigned-bootstrap prod-ca\nkubectl get certificate prod-root-ca -n cert-manager\nkubectl get secret prod-root-ca -n cert-manager\n```\n\nExpected: both ClusterIssuers and `Certificate/prod-root-ca` become Ready, and Secret `prod-root-ca` exists in namespace `cert-manager`. The PROD root private key must remain in the PROD cluster and must never be copied from or to DEV.\n\nThe PROD Gateway leaf certificate is defined at `config/prod/cert-manager/gateway-certificate.yaml`. It covers `grafana.prod.home.arpa` and `argocd.prod.home.arpa` and creates Secret `prod-observability-tls` in `envoy-gateway-system`. Apply it only after `prod-ca` is Ready and the PROD Gateway namespace exists:\n\n```bash\nkubectl apply -f config/prod/cert-manager/gateway-certificate.yaml\nkubectl get certificate prod-observability-tls -n envoy-gateway-system\nkubectl get secret prod-observability-tls -n envoy-gateway-system\n```\n\nThe PROD Gateway HTTPS listener will reference this Secret in a subsequent Gateway configuration change. Do not add the HTTPS listener until the certificate is Ready and the Secret exists.\n\n## Scope boundaries

- This stage does not change the existing Envoy Gateway HTTP listener.
- This stage does not configure Vault TLS or change the current Vault/ESO transport decision.
- No ACME account, DNS credentials, or private keys are committed.
- DEV and PROD cert-manager resources are separate; each cluster uses its own CA Secret and leaf certificate.
- This repository remains an infrastructure configuration and operations record, not an Argo CD application source.
