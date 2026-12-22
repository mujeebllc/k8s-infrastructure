# Argo Rollouts (DEV)

## Purpose

Argo Rollouts is the progressive-delivery controller for Kubernetes. It extends the Deployment API with the `Rollout` custom resource and manages strategies such as blue-green and canary.

Argo CD and Argo Rollouts have separate responsibilities:
- Argo CD reconciles application resources from Git.
- Argo Rollouts controls the rollout strategy and progression of application versions.

The controller is installed as cluster infrastructure. Application-specific `Rollout` resources remain in the dedicated GitOps repository, `ci-cd-guru-s/notes-gitops`. Do not connect `mujeebllc/k8s-infrastructure` to Argo CD as an application source.

## DEV installation configuration

| Setting | Value |
|---|---|
| Namespace | `argo-rollouts` |
| Release | `v1.11.0` |
| Configuration | `config/dev/argo-rollouts/` |
| Upstream manifest | `argoproj/argo-rollouts`, tag `v1.11.0` |
| Controller image | `quay.io/argoproj/argo-rollouts:v1.11.0` |

The upstream tagged manifest currently specifies the controller image with the mutable `latest` tag. The local Kustomize configuration overrides it to the matching immutable release tag.

## Install in DEV

First confirm that the DEV context is selected:

```bash
kubectl config current-context
kubectl get nodes
```

From the repository root, apply the pinned installation:

```bash
kubectl apply --server-side --force-conflicts -k config/dev/argo-rollouts
```

This installs the Argo Rollouts CRDs, namespace, RBAC, ServiceAccount, controller Deployment, and related resources. It does not modify the existing Argo CD installation.

## Verification

```bash
kubectl get pods -n argo-rollouts -o wide
kubectl get deployment argo-rollouts -n argo-rollouts
kubectl rollout status deployment/argo-rollouts -n argo-rollouts --timeout=180s
kubectl get crds | grep argoproj.io
kubectl get crd rollouts.argoproj.io
kubectl get crd analysisruns.argoproj.io
kubectl get crd analysistemplates.argoproj.io
kubectl get crd experiments.argoproj.io
```

Confirm the controller Pod is Ready and the CRDs are Established before applying application `Rollout` resources.

The optional `kubectl-argo-rollouts` CLI plugin provides commands such as `kubectl argo rollouts get rollout` and `kubectl argo rollouts promote`. It is a workstation-side convenience and is not required for the controller to function.

## Application integration boundary

The current notes application manifests are maintained in `ci-cd-guru-s/notes-gitops`:
- Backend: blue-green strategy, active Service `backend`, preview Service `backend-preview`, and manual promotion.
- Frontend: canary strategy with staged weights and timed pauses.

Those resources are separate from this controller installation. Install and verify the controller in DEV first; then reconcile the application GitOps repository through Argo CD when its repository/Application integration is configured. No application Rollout has been applied to a cluster as part of this infrastructure installation.

## Production promotion

Do not apply this DEV configuration to PROD automatically. Promote only after DEV controller health and application rollout behavior have been reviewed. PROD installation should use a separately reviewed configuration and the same pinned release unless a deliberate version change is approved.
