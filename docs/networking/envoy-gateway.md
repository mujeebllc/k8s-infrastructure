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
| Namespace | `envoy-gateway-system` |
| Envoy Gateway chart | 1.10.0 |
| Gateway API | 1.6.1 (installed by the chart) |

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

The initial Gateway API resources are committed at `config/dev/envoy-gateway.yaml`. They define:

- A cluster-scoped `GatewayClass` named `eg`, handled by Envoy Gateway.
- A Gateway named `eg` in `envoy-gateway-system`.
- An HTTP listener on port 80.
- Route attachment from all namespaces, so application teams can create HTTPRoutes in their own namespaces.

Apply the resources:

```bash
kubectl apply -f config/dev/envoy-gateway.yaml
```

Wait for the GatewayClass and Gateway to be accepted/programmed:

```bash
kubectl get gatewayclass eg
kubectl get gateway eg -n envoy-gateway-system -o yaml
kubectl get gateway eg -n envoy-gateway-system -w
```

Inspect the Envoy Proxy Service created by the controller:

```bash
kubectl get svc -n envoy-gateway-system \
  -l gateway.envoyproxy.io/owning-gateway-namespace=envoy-gateway-system, gateway.envoyproxy.io/owning-gateway-name=eg
```

The service should be type `LoadBalancer` and receive an address from the MetalLB pool. Do not create a second independent LoadBalancer Service for this Gateway.

After the Gateway is Programmed and has an external address:

1. Deploy a temporary test application and Service.
2. Create an `HTTPRoute` in the application's namespace with `parentRefs` pointing to Gateway `eg` in `envoy-gateway-system`.
3. Test routing from a client on the node network.
4. Remove the temporary application and route, but retain the Gateway infrastructure.

## Validation criteria

- Envoy Gateway controller Deployment is Available.
- Gateway API CRDs are installed.
- A GatewayClass is accepted.
- A Gateway becomes Programmed.
- The Envoy Proxy Service receives an address from the DEV MetalLB pool.
- An HTTPRoute is Accepted and successfully routes a request to its backend Service.
- The route is reachable from a client on the node network.

Controller readiness alone does not prove that external ingress traffic works.

## Operational notes

- The DEV MetalLB pool `10.11.119.8-10.11.119.12` was selected based on an ICMP scan; this does not prove that the addresses are unallocated. Formal reservation/exclusion from DHCP is still pending with the network team.
- MetalLB Layer 2 mode is intended for clients on the same Layer 2 segment. Access from other subnets requires suitable network routing.
- HTTP is used for the initial routing test. TLS termination will be configured in a later stage after cert-manager is deployed.
- Keep the Envoy Gateway chart version pinned in `versions.env`; do not use the moving `latest` chart.
- Production deployment is out of scope for this DEV stage.

## DEV deployment status

**Controller installed and verified on 2026-12-10.** Helm release `eg` is deployed at chart/app version 1.10.0. The `envoy-gateway` Deployment is Available (1/1), its controller Pod is Running, and the Gateway API `Gateway` and `HTTPRoute` CRDs exist. The certificate-generation Job completed successfully. No GatewayClass, Gateway, Envoy Proxy Service or HTTPRoute has been created or validated yet.
