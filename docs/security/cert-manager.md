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

The Helm values are maintained at `config/dev/cert-manager/values.yaml`. The chart version is maintained in the repository-root `versions.env`.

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

## Acceptance criteria

Before cert-manager is considered validated on this Kubernetes version, verify:

1. All cert-manager deployments become Available.
2. The cert-manager CRDs are registered and established.
3. A test issuer reaches Ready.
4. A test Certificate reaches Ready and creates its TLS Secret.
5. Envoy Gateway successfully serves HTTPS using that Secret.
6. Certificate renewal is demonstrated or its renewal behavior is otherwise verified.

Record actual command output and dates here after testing. Do not mark these criteria complete before observing the results.

## Scope boundaries

- This stage does not change the existing Envoy Gateway HTTP listener.
- This stage does not configure Vault TLS or change the current Vault/ESO transport decision.
- No ClusterIssuer, ACME account, DNS credentials, or private keys are committed in this stage.
- No cert-manager resources are deployed to PROD by this configuration.
- This repository remains an infrastructure configuration and operations record, not an Argo CD application source.
