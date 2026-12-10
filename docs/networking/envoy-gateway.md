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

## Next configuration stage

After the controller is Ready:

1. Create an Envoy Gateway `GatewayClass`.
2. Create a `Gateway` with an HTTP listener.
3. Confirm that its generated Envoy Proxy Service has type `LoadBalancer` and receives an address from the MetalLB pool.
4. Deploy a temporary test application and expose it with an `HTTPRoute`.
5. Test routing from a client on the node network.
6. Remove the temporary test application and route, but retain the Gateway infrastructure.

Do not create a second independent LoadBalancer Service for the same Gateway. The Gateway API controller manages the Envoy Proxy Service for the Gateway.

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

**Planned.** The chart version and installation procedure are pinned and documented. The controller, GatewayClass, Gateway, LoadBalancer Service and HTTPRoute have not yet been deployed or validated.
