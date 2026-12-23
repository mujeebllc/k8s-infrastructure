# Envoy Gateway (DEV)

## Purpose

Envoy Gateway provides north-south HTTP/HTTPS ingress for applications running in the DEV Kubernetes cluster.

The traffic path is:

```text
External client
    |
    v
MetalLB LoadBalancer IP
    |
    v
Envoy Proxy data plane
    |
    v
Gateway API Gateway / HTTPRoute
    |
    v
Kubernetes Service
    |
    v
Application Pods
```

Envoy Gateway is the control plane that watches Gateway API resources and configures Envoy Proxy instances. This deployment uses Envoy Gateway only as the cluster ingress layer; it is not a service-mesh deployment.

**API distinction:** Envoy Gateway is configured with Gateway API resources such as `GatewayClass`, `Gateway` and `HTTPRoute`. It does not use the traditional `networking.k8s.io/v1` `Ingress` resource as its primary configuration API.

## DEV environment

| Setting | Value |
|---|---|
| Kubernetes | 1.37.4 |
| Cluster network | 10.11.119.0/24 |
| MetalLB pool | 10.11.119.8-10.11.119.12 |
| Gateway namespace | `envoy-gateway-system` |
| Envoy Gateway Helm release | `eg` |
| Envoy Gateway chart/app version | 1.10.0 |
| GatewayClass | `eg` |
| Gateway | `eg` |
| Gateway API | 1.6.1 (installed by the chart) |
| Gateway external IP | `10.11.119.8` |

Envoy Gateway 1.10.0 lists Kubernetes 1.37 as a tested version in its compatibility matrix.

## Install

Run from a machine with a working `kubectl` context pointing to the DEV cluster and Helm 3 installed.

Check the target cluster before making changes:

```bash
kubectl config current-context
kubectl get nodes
helm version
```

Install the pinned Envoy Gateway Helm chart. The chart installs the compatible Gateway API CRDs by default:

```bash
helm upgrade --install eg oci://docker.io/envoyproxy/gateway-helm \
  --version 1.10.0 \
  --namespace envoy-gateway-system \
  --create-namespace
```

Wait for the controller:

```bash
kubectl wait --namespace envoy-gateway-system \
  --for=condition=Available deployment/envoy-gateway \
  --timeout=5m
```

Verify the installation:

```bash
helm list -n envoy-gateway-system
kubectl get deployments,pods -n envoy-gateway-system -o wide
kubectl get crd gateways.gateway.networking.k8s.io
kubectl get crd httproutes.gateway.networking.k8s.io
kubectl get gatewayclass
```

## Create the DEV Gateway

The Gateway API resources are committed at `config/dev/envoy-gateway.yaml`. They define:

- A cluster-scoped `GatewayClass` named `eg`, handled by Envoy Gateway.
- A Gateway named `eg` in `envoy-gateway-system`.
- An HTTP listener on port 80.
- An HTTPS listener on port 443 with TLS termination using the cert-manager Secret `dev-observability-tls`.
- Route attachment from all namespaces, so application teams can create HTTPRoutes in their own namespaces.

Apply the resources:

```bash
kubectl apply -f config/dev/envoy-gateway.yaml
```

Verify GatewayClass and Gateway status:

```bash
kubectl get gatewayclass eg
kubectl get gateway eg -n envoy-gateway-system -o yaml
```

A successful Gateway reports `Accepted=True` and `Programmed=True`. The Envoy Proxy data-plane workload is created by Envoy Gateway.

Inspect the Envoy Proxy Service:

```bash
kubectl get svc -n envoy-gateway-system
kubectl get pods -n envoy-gateway-system -o wide
kubectl get endpointslices -n envoy-gateway-system
```

The proxy Service should be type `LoadBalancer` and receive an address from the MetalLB pool. Do not create a second independent LoadBalancer Service for this Gateway.

## HTTPS listener and certificate

The HTTPS listener terminates TLS at the Gateway using the cert-manager-managed Secret
`dev-observability-tls` in namespace `envoy-gateway-system`. The Certificate resource
is tracked at `config/dev/cert-manager/gateway-certificate.yaml` and is issued by the
`dev-ca` ClusterIssuer.

The certificate covers these private-network hostnames:

- `grafana.dev.home.arpa`
- `argocd.dev.home.arpa`

Clients on the local network must resolve both names to `10.11.119.8`, either through
the local DNS service or a hosts-file entry. The DEV root CA certificate must be trusted
by each client for browsers and command-line clients to validate the Gateway certificate.

Apply the Gateway configuration after the certificate Secret exists:

```bash
kubectl apply -f config/dev/envoy-gateway.yaml
kubectl get gateway eg -n envoy-gateway-system
kubectl get svc -n envoy-gateway-system
```

The Gateway should report `Programmed=True`, and the Envoy Proxy LoadBalancer Service
should expose port 443 in addition to the existing HTTP and PostgreSQL TCP ports.

## DEV Grafana HTTPS route

The Grafana application route is tracked at
`config/dev/observability/grafana-httproute.yaml`. It is created in the
`monitoring` namespace and attaches to the Gateway's HTTPS listener:

| Setting | Value |
|---|---|
| HTTPRoute | `monitoring/grafana` |
| Parent Gateway | `envoy-gateway-system/eg` |
| Listener | `https` |
| Hostname | `grafana.dev.home.arpa` |
| Backend Service | `monitoring/kube-prometheus-stack-grafana:80` |

Apply and verify:

```bash
kubectl apply -f config/dev/observability/grafana-httproute.yaml
kubectl get httproute grafana -n monitoring -o yaml
kubectl describe httproute grafana -n monitoring
```

The route should report `Accepted=True` and `ResolvedRefs=True`. The HTTPS
listener should show one attached route. Test from a client that resolves
`grafana.dev.home.arpa` to `10.11.119.8` and trusts the DEV root CA:

```bash
curl -I https://grafana.dev.home.arpa/
```

This route configures HTTPS access only. HTTP-to-HTTPS redirection is not
configured here.

## HTTP routing validation

For validation, a temporary NGINX application was deployed in namespace `envoy-test`, with a ClusterIP Service named `nginx` and an `HTTPRoute` named `nginx`. The route referenced Gateway `eg` in namespace `envoy-gateway-system` and forwarded requests to Service `nginx` on port 80. After successful internal and external tests, the entire `envoy-test` namespace was deleted. The NGINX backend and test HTTPRoute are no longer present.

The route reported `Accepted=True` and `ResolvedRefs=True` during the test. The Gateway listener had one attached route while the test route existed. The test namespace has since been removed, so these commands are historical validation commands and should not be expected to return resources now.

Test from the Kubernetes cluster/node environment:

```bash
curl -i http://10.11.119.8/
```

Test from an external client on the node network. For Windows PowerShell:

```powershell
curl.exe -i http://10.11.119.8/
```

Both internal and external HTTP requests returned the NGINX welcome page successfully. This validates the complete path from the client through the MetalLB address and Envoy Proxy to the backend Service and Pod.

## Validation results

- Envoy Gateway Helm release `eg`, chart/app version 1.10.0, is deployed.
- Envoy Gateway controller Deployment is Available (1/1).
- Gateway API `Gateway` and `HTTPRoute` CRDs are installed.
- GatewayClass `eg` reports `Accepted=True`.
- Gateway `eg` reports `Accepted=True` and `Programmed=True`.
- Gateway listener is programmed and its references are resolved.
- Envoy Proxy Deployment is Available (1/1); its Pod is Ready (2/2).
- MetalLB assigned external IP `10.11.119.8` to the Envoy Proxy LoadBalancer Service.
- Test HTTPRoute successfully routed to the NGINX backend; the temporary test namespace and route have since been deleted.
- HTTP access was verified from both the cluster/node environment and an external Windows PowerShell client.

## Operational notes

- The DEV MetalLB pool `10.11.119.8-10.11.119.12` was selected based on an ICMP scan; this does not prove that the addresses are unallocated. Formal reservation/exclusion from DHCP is still pending with the network team.
- MetalLB Layer 2 mode is intended for clients on the same Layer 2 segment. Access from other subnets requires suitable network routing.
- HTTP port 80 remains configured. HTTPS is enabled on port 443 for the local observability hostnames; application HTTPRoutes and HTTP-to-HTTPS redirection are configured separately.
- Keep the Envoy Gateway chart version pinned in `versions.env`; do not use the moving `latest` chart.
- Production deployment is out of scope for this DEV stage.
- The temporary NGINX workload in `envoy-test` was only a validation backend and has been removed. No application HTTPRoute is currently attached.

## DEV deployment status

**Deployed and end-to-end HTTP validated on 2026-12-10.** Envoy Gateway 1.10.0 is installed, GatewayClass and Gateway are accepted, the Gateway is programmed, and its Envoy Proxy data plane is healthy. MetalLB assigned `10.11.119.8`. An NGINX test backend was reached successfully through the HTTPRoute from both an internal client and an external Windows PowerShell client. The temporary `envoy-test` namespace was then deleted. The Gateway and Envoy data plane remain deployed; no application HTTPRoute is currently attached. TLS termination is configured using the DEV CA. Application HTTPRoutes and production application routes are not yet configured.


## PostgreSQL TCP access

The DEV Gateway also exposes the PostgreSQL service through a TCP listener:

| Setting | Value |
|---|---|
| Gateway address | `10.11.119.8` |
| TCP listener | `5432` |
| TCPRoute | `database/postgres` |
| Backend | `database/postgres:5432` |

The Gateway listener and TCPRoute are tracked in:

- `config/dev/envoy-gateway.yaml`
- `config/dev/postgres/tcp-route.yaml`

The PostgreSQL Service remains `ClusterIP`; the TCPRoute forwards traffic through the existing Envoy Gateway LoadBalancer. PostgreSQL password authentication remains required, with the password synchronized from Vault by External Secrets Operator.

Connect from a client with network access to the DEV MetalLB address:

```bash
psql -h 10.11.119.8 -p 5432 -U postgres -d postgres
```

This is private-network access only. TLS and client-certificate authentication are not configured in this stage.

## DEV Argo CD HTTPS route

The Argo CD route is tracked at `config/dev/argocd/httproute.yaml`. It is created in
the `argocd` namespace and attaches to the Gateway HTTPS listener:

| Setting | Value |
|---|---|
| HTTPRoute | `argocd/argocd` |
| Parent Gateway | `envoy-gateway-system/eg` |
| Listener | `https` |
| Hostname | `argocd.dev.home.arpa` |
| Backend Service | `argocd/argocd-server:80` |

Argo CD's server parameter `server.insecure: "true"` is tracked as a Kustomize patch
in `config/dev/argocd/server-config-patch.yaml`. This is required for the selected
TLS-termination design: clients use HTTPS to Envoy, and Envoy forwards HTTP to the
Argo CD Service on port 80. Do not apply the HTTPRoute without applying the Argo CD
Kustomize configuration containing this patch.

Apply and verify:

~~~bash
kubectl apply --server-side --force-conflicts -k config/dev/argocd
kubectl rollout restart deployment/argocd-server -n argocd
kubectl rollout status deployment/argocd-server -n argocd
kubectl apply -f config/dev/argocd/httproute.yaml
kubectl get httproute argocd -n argocd -o yaml
~~~

The route should report `Accepted=True` and `ResolvedRefs=True`. Test from a client
that resolves `argocd.dev.home.arpa` to `10.11.119.8` and trusts the DEV root CA:

~~~bash
curl -I https://argocd.dev.home.arpa/
~~~
