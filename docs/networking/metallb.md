# MetalLB (DEV)

## Purpose

MetalLB provides `LoadBalancer` IP allocation and advertisement for a bare-metal or VM-based Kubernetes cluster that has no cloud load-balancer integration.

DEV uses Layer 2 advertisement on the node network. MetalLB assigns a virtual IP from a reserved address pool and answers ARP requests for that IP.

## DEV network inputs

| Setting | Value |
|---|---|
| Node subnet | `10.11.119.0/24` |
| Gateway | `10.11.119.1` |
| Candidate pool | `10.11.119.240-10.11.119.250` |

**Do not apply the candidate pool until every address is confirmed unused and excluded from DHCP/IPAM.** Replace it in `config/dev/metallb-pool.yaml` if the network administrator reserves a different range.

## Install

This cluster uses kube-proxy. Strict ARP is required only when kube-proxy runs in IPVS mode. Check its mode:

```bash
kubectl get configmap kube-proxy -n kube-system -o yaml | grep -E '^[[:space:]]*mode:|strictARP'
```

If the mode is `ipvs`, set `strictARP: true` in the kube-proxy ConfigMap's `KubeProxyConfiguration` and restart the kube-proxy DaemonSet. Do not change this setting for the default iptables mode.

Install the pinned MetalLB native manifest (appropriate for this Layer 2-only deployment):

```bash
kubectl apply -f https://raw.githubusercontent.com/metallb/metallb/v0.16.2/config/manifests/metallb-native.yaml
kubectl wait -n metallb-system --for=condition=Ready pod -l app=metallb,component=controller --timeout=180s
kubectl wait -n metallb-system --for=condition=Ready pod -l app=metallb,component=speaker --timeout=180s
```

## Configure the address pool and Layer 2 advertisement

Create `config/dev/metallb-pool.yaml` after confirming the pool is reserved:

```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: dev-pool
  namespace: metallb-system
spec:
  addresses:
    - 10.11.119.240-10.11.119.250
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: dev-l2
  namespace: metallb-system
spec:
  ipAddressPools:
    - dev-pool
```

Apply and inspect:

```bash
kubectl apply -f config/dev/metallb-pool.yaml
kubectl get ipaddresspools,l2advertisements -n metallb-system
kubectl get pods -n metallb-system -o wide
```

## Test a LoadBalancer service

```bash
kubectl create deployment metallb-test --image=nginx:stable
kubectl expose deployment metallb-test --port=80 --type=LoadBalancer
kubectl get svc metallb-test -w
```

Wait for `EXTERNAL-IP` to be allocated from the configured pool. From a machine on the same Layer 2 network, test the assigned address:

```bash
curl http://<EXTERNAL-IP>
```

Clean up the test workload after successful verification:

```bash
kubectl delete service metallb-test
kubectl delete deployment metallb-test
```

## Validation criteria

- Controller Deployment is Ready.
- Speaker DaemonSet has one Ready pod per eligible node.
- The IPAddressPool and L2Advertisement are accepted.
- A test LoadBalancer Service receives an address from the pool.
- The assigned address is reachable from the node network.

## Operational notes

- The address pool must not overlap DHCP leases or addresses assigned to hosts.
- Layer 2 mode uses ARP and is intended for clients on the same Layer 2 segment. Routing the VIPs from other subnets requires suitable network routing.
- Layer 2 mode elects one speaker node to announce a given service IP. It does not provide multi-node active-active ingress bandwidth.
- Remove the test Service and Deployment after validation; retain the MetalLB installation and pool configuration.
