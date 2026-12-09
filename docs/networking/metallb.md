# MetalLB (DEV)

## Purpose

MetalLB provides `LoadBalancer` IP allocation and advertisement for a bare-metal or VM-based Kubernetes cluster that has no cloud load-balancer integration.

DEV uses Layer 2 advertisement on the node network. MetalLB assigns a virtual IP from a reserved address pool and answers ARP requests for that IP.

## DEV network inputs

| Setting | Value |
|---|---|
| Node subnet | `10.11.119.0/24` |
| Gateway | `10.11.119.1` |
| Candidate pool | `10.11.119.8-10.11.119.12` |

**Selected DEV pool:** `10.11.119.8-10.11.119.12`. This range was selected based on an ICMP scan, which does not prove that the addresses are unallocated. The user intends to coordinate formal reservation with the network team later. Applying it before confirmation carries an IP-conflict risk.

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

The manifest is committed at `config/dev/metallb-pool.yaml`. Apply it:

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


## DEV deployment status

**Validated on 2026-12-09**

- MetalLB controller: 1/1 Running.
- Speaker DaemonSet: 3/3 pods Running across the three DEV nodes.
- `dev-pool` and `dev-l2` resources: created successfully.
- Test `LoadBalancer` Service: assigned `10.11.119.8` from the configured pool.
- Test Service and Deployment: deleted after allocation test.

The test confirmed address allocation by MetalLB. Reachability from an external client on the node network was not recorded, so external connectivity is not yet verified.

The selected pool still needs formal reservation/exclusion from DHCP by the network team.
