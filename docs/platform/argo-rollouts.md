# Argo Rollouts

## Purpose and ownership

Argo Rollouts is the progressive-delivery controller for Kubernetes. It extends the Kubernetes API with the `Rollout` custom resource and manages deployment strategies such as blue-green and canary.

Argo CD and Argo Rollouts have separate responsibilities:

- Argo CD reconciles application resources from Git.
- Argo Rollouts controls rollout strategy and progression between application versions.

The Rollouts controller is installed as cluster infrastructure. Application-specific `Rollout` resources remain in the application GitOps repository, `ci-cd-guru-s/notes-gitops`. This infrastructure repository must not be registered as an Argo CD application source.

## Version

| Setting | Value |
|---|---|
| Release | `v1.11.0` |
| Version pin | `ARGO_ROLLOUTS_VERSION` in `versions.env` |
| DEV configuration | `config/dev/argo-rollouts/` |
| PROD configuration | `config/prod/argo-rollouts/` |

The upstream tagged installation manifest is used. The Kustomize configuration explicitly overrides the controller image tag because the upstream manifest uses a mutable image tag.

## DEV status

**Installed and verified on 2026-12-22.** The controller runs in namespace `argo-rollouts`; its Pod was verified `1/1 Running` with zero restarts. The five Argo Rollouts CRDs are registered:

- `rollouts.argoproj.io`
- `analysisruns.argoproj.io`
- `analysistemplates.argoproj.io`
- `clusteranalysistemplates.argoproj.io`
- `experiments.argoproj.io`

This verifies controller installation and CRD registration. It does not mean application Rollouts have been applied or exercised.

## Install or reconcile in DEV

First confirm the target context:

```bash
kubectl config current-context
kubectl get nodes -o wide
```

From the repository root:

```bash
kubectl apply --server-side -k config/dev/argo-rollouts
```

Server-side apply is required for this upstream manifest because the large CRD schemas exceed the Kubernetes annotation-size limit when applied client-side.

Verify:

```bash
kubectl get pods -n argo-rollouts -o wide
kubectl get deployment argo-rollouts -n argo-rollouts
kubectl rollout status deployment/argo-rollouts -n argo-rollouts --timeout=180s
kubectl get crd rollouts.argoproj.io
kubectl get crd analysisruns.argoproj.io
kubectl get crd analysistemplates.argoproj.io
kubectl get crd clusteranalysistemplates.argoproj.io
kubectl get crd experiments.argoproj.io
```

## PROD status

**Installed and verified on 2026-12-22.** The pinned `config/prod/argo-rollouts/` configuration was applied to the PROD cluster using server-side apply. The controller runs in namespace `argo-rollouts`; its Pod was verified `1/1 Running` with zero restarts, the Deployment was `1/1 Available`, and the rollout completed successfully. All five Argo Rollouts CRDs are registered.

The initial client-side `kubectl apply -k` created the namespace, controller resources, and the Experiments CRD, but the other four CRDs were rejected because their `kubectl.kubernetes.io/last-applied-configuration` annotations exceeded Kubernetes' 262,144-byte annotation limit. Reapplying the same configuration with server-side apply successfully registered all five CRDs and reconciled the controller resources.

## Install or reconcile in PROD

First confirm the target context and node inventory:

```bash
kubectl config current-context
kubectl get nodes -o wide
```

From the repository root:

```bash
kubectl apply --server-side -k config/prod/argo-rollouts
```

Use server-side apply for this manifest; do not use client-side `kubectl apply -k` because the CRD schemas exceed the client-side last-applied annotation limit.

Verify:

```bash
kubectl get pods,deployments,services -n argo-rollouts
kubectl rollout status deployment/argo-rollouts -n argo-rollouts --timeout=180s
kubectl get crd rollouts.argoproj.io
kubectl get crd analysisruns.argoproj.io
kubectl get crd analysistemplates.argoproj.io
kubectl get crd clusteranalysistemplates.argoproj.io
kubectl get crd experiments.argoproj.io
```

## Application integration boundary

The notes application manifests are maintained in `ci-cd-guru-s/notes-gitops`:

- Backend: blue-green strategy, active Service `backend`, preview Service `backend-preview`, and manual promotion.
- Frontend: canary strategy with staged weights and pauses.

Those application resources are separate from this controller installation. Argo CD can reconcile the application manifests after its application repository integration is configured. Do not infer application rollout success from controller readiness.

The optional `kubectl-argo-rollouts` CLI plugin provides commands such as `kubectl argo rollouts get rollout` and `kubectl argo rollouts promote`. It is a workstation-side convenience and is not required for the controller to function.
