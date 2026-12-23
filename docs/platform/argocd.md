# Argo CD (DEV)

## Purpose and scope

Argo CD is installed in the DEV Kubernetes cluster for future application delivery. It is not used to manage the infrastructure documentation repository `mujeebllc/k8s-infrastructure`. That repository remains a record of infrastructure configuration, commands, verification, and operational decisions.

No Git repository has been registered with Argo CD, no Applications have been created, and no GitHub PAT has been configured. These are intentionally not part of the current installation state.

## DEV installation

| Setting | Value |
|---|---|
| Kubernetes namespace | `argocd` |
| Argo CD release | `v3.6.3` |
| Installation configuration | `config/dev/argocd/` |
| Server Service | `argocd-server` |
| Server Service type | ClusterIP |
| Server ClusterIP | `10.109.104.156` |
| Service ports | `80/TCP`, `443/TCP` |
| UI/API external exposure | None; access through port forwarding |

The installation configuration references the official Argo CD v3.6.3 installation manifest and is applied using Kustomize:

~~~bash
kubectl apply -f config/dev/argocd/namespace.yaml

kubectl apply \
  --server-side \
  --force-conflicts \
  -k config/dev/argocd
~~~

## Verified state (2026-12-10)

The supplied cluster inspection confirmed all seven Argo CD Pods were `1/1 Running` with zero restarts:

| Component | Pod | Node |
|---|---|---|
| Application controller | `argocd-application-controller-0` | `k8s-dev-w2` |
| ApplicationSet controller | `argocd-applicationset-controller-56846db5fb-b5hxd` | `k8s-dev-w2` |
| Dex server | `argocd-dex-server-5fd759dd9-tx78w` | `k8s-dev-w1` |
| Notifications controller | `argocd-notifications-controller-84cb67fc5d-d7tql` | `k8s-dev-w2` |
| Redis | `argocd-redis-86d4d669f7-rm7lw` | `k8s-dev-w1` |
| Repo server | `argocd-repo-server-966c64566-g7vld` | `k8s-dev-w2` |
| API/UI server | `argocd-server-677c666df4-qbm9b` | `k8s-dev-w1` |

The application controller StatefulSet was 1/1 Ready. All six Deployments were 1/1 Available. The server Service had active Pod endpoints. The Applications query returned no resources, and the only AppProject was the built-in `default` project.

The Argo CD CLI was not available in the shell used for verification; the CLI version command produced no output. The Kubernetes API checks and browser login were used to validate the installation.

## UI access

The Argo CD server remains a ClusterIP service. For local access, run this on a machine with the DEV kubeconfig/context:

~~~bash
kubectl port-forward -n argocd svc/argocd-server 8080:443
~~~

If the port-forward runs on the remote master and the browser is on a Windows workstation, create an SSH tunnel from Windows:

~~~powershell
ssh -L 8080:127.0.0.1:8080 inara@10.11.119.2
~~~

Then open `https://localhost:8080` in the browser. Keep the port-forward and SSH tunnel sessions running while using the UI.

The initial admin password was retrieved from the `argocd-initial-admin-secret` Secret through a local terminal, used for first login, and changed after login. The changed password is not recorded in this repository. Never commit Argo CD credentials.

## Current configuration status

- Argo CD is installed and healthy in the DEV cluster.
- The admin password has been changed from the initial generated password.
- No Applications or additional AppProjects have been created.
- No Git repository, GitHub PAT, Helm repository, or private registry credentials have been configured.
- The infrastructure repository is not and must not be registered as an Argo CD application source.
- The server UI/API is not exposed through a LoadBalancer, NodePort, Gateway, or public endpoint.

## Next integration boundary

When application delivery is configured later, Argo CD can consume an application repository or a dedicated GitOps repository. Credentials for a private Git repository may be stored in Vault and synchronized by External Secrets Operator into a Kubernetes Secret in namespace `argocd`, using the labels and credential fields expected by Argo CD. That integration has not been configured yet.

Vault and ESO are independent infrastructure services. Argo CD does not need to manage Vault or ESO for their existing Kubernetes authentication and secret synchronization integration to function. Application-specific `ExternalSecret` resources may be managed by Argo CD later, while ESO remains responsible for creating the resulting Kubernetes Secrets.

## Validation commands

~~~bash
kubectl get pods -n argocd -o wide
kubectl get deployments -n argocd
kubectl get statefulsets -n argocd
kubectl get services -n argocd
kubectl get endpoints -n argocd
kubectl get applications -n argocd
kubectl get appprojects -n argocd
kubectl get crds | grep argoproj.io
kubectl get --raw='/readyz'
~~~

## DEV Gateway access

Argo CD is exposed on the DEV local network through the Envoy Gateway HTTPS listener.
The tracked configuration in `config/dev/argocd/` includes a Kustomize patch setting
`server.insecure: "true"`. This makes the Argo CD server speak HTTP behind Envoy;
client-facing TLS is terminated by Envoy using the shared DEV certificate.

| Setting | Value |
|---|---|
| URL | `https://argocd.dev.home.arpa` |
| Gateway | `envoy-gateway-system/eg` |
| Listener | `https` (443) |
| HTTPRoute | `argocd/argocd` |
| Backend Service | `argocd/argocd-server:80` |
| TLS termination | Envoy Gateway; cert-manager Secret `dev-observability-tls` |

Apply the Argo CD Kustomize configuration to update the server parameter, then apply
the HTTPRoute:

~~~bash
kubectl apply --server-side --force-conflicts -k config/dev/argocd
kubectl rollout restart deployment/argocd-server -n argocd
kubectl rollout status deployment/argocd-server -n argocd
kubectl apply -f config/dev/argocd/httproute.yaml
~~~

The Argo CD server Deployment must roll out with the updated parameter. Verify the
Deployment and route conditions before testing the URL:

~~~bash
kubectl rollout status deployment/argocd-server -n argocd
kubectl get configmap argocd-cmd-params-cm -n argocd -o yaml
kubectl get httproute argocd -n argocd -o yaml
~~~

The route should report `Accepted=True` and `ResolvedRefs=True`. Client machines must
resolve `argocd.dev.home.arpa` to `10.11.119.8` and trust the DEV root CA certificate.
