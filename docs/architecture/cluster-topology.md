# DEV Kubernetes Cluster Topology

## 1. Purpose

This document records the planned and currently prepared topology of the DEV Kubernetes cluster. It is the architecture reference for the cluster build documented in this repository.

The DEV cluster is being built with **kubeadm** on Ubuntu virtual machines. Node hostnames and static IP addresses were configured before running the repository's bootstrap scripts. The bootstrap process preserves those existing settings.

This document describes the DEV environment only. The PROD environment is out of scope for this build stage and will be documented separately when it is prepared.

## 2. Cluster overview

| Property | Value |
|---|---|
| Cluster name | `dev` |
| Kubernetes distribution | kubeadm |
| Control-plane topology | Single control-plane node |
| Worker topology | Two worker nodes |
| Operating system | Ubuntu 22.04.5 LTS |
| Kubernetes version installed | v1.37.4 |
| Container runtime | containerd 2.4.2 |
| Container runtime interface | CRI |
| Node network | `10.11.119.0/24` |
| Cluster status | Three nodes Ready; Calico v3.33.1 healthy |

The cluster currently consists of three VMs on the same node subnet.

## 3. Node inventory and roles

| Node | Hostname | Static IP address | Role |
|---|---|---|---|
| DEV control plane | `k8s-dev-master` | `10.11.119.2/24` | Control plane |
| DEV worker 1 | `k8s-dev-w1` | `10.11.119.3/24` | Worker |
| DEV worker 2 | `k8s-dev-w2` | `10.11.119.4/24` | Worker |

### Control-plane node

**Hostname:** `k8s-dev-master`  
**Address:** `10.11.119.2/24`

The control-plane node will host the Kubernetes control-plane components created by `kubeadm init`, including:

- kube-apiserver
- kube-controller-manager
- kube-scheduler
- etcd (the kubeadm-managed local control-plane datastore)

The node is currently prepared with the required Kubernetes packages and container runtime. The control plane has **not** yet been initialized.

### Worker nodes

**Worker 1:** `k8s-dev-w1`, `10.11.119.3/24`  
**Worker 2:** `k8s-dev-w2`, `10.11.119.4/24`

The worker nodes will run application workloads and supporting cluster workloads after they join the cluster. Neither worker has joined yet.

## 4. Network layout

All three nodes are configured on the following subnet:

| Network property | Current value |
|---|---|
| Node subnet | `10.11.119.0/24` |
| Default gateway | `10.11.119.1` |
| Control-plane node | `10.11.119.2` |
| Worker 1 | `10.11.119.3` |
| Worker 2 | `10.11.119.4` |

The node subnet is the existing VM network. It is distinct from the Kubernetes Pod network and Service network.

The selected cluster network values are:

| Cluster network property | Value | Purpose |
|---|---|---|
| API server advertise address | `10.11.119.2` | Control-plane node address |
| API server port | `6443` | Kubernetes API |
| Pod CIDR | `172.20.0.0/16` | Pod network selected and used for the corrected kubeadm initialization |
| Service CIDR | `10.96.0.0/12` | ClusterIP service virtual addresses |
| MetalLB address pool | Not selected | To be chosen before MetalLB installation |

The original Pod CIDR `192.168.0.0/16` overlapped the Windows Wi-Fi subnet `192.168.254.0/23` and must not be retained. The revised Pod CIDR is `172.20.0.0/16`. The user-reported Proxmox networks are `10.1.14.0/24` and `10.11.119.0/24`; neither overlaps the revised Pod CIDR. The revised Pod CIDR also does not overlap the reported Windows Wi-Fi subnet or Service CIDR. This review is limited to networks disclosed so far; any additional VPN or routed networks must also be checked. The API endpoint is the control-plane node itself; this single-control-plane design does not currently use a highly available virtual endpoint.

## 5. Node software baseline

The bootstrap and validation process has completed on all three DEV nodes.

| Component | Installed / configured state |
|---|---|
| Operating system | Ubuntu 22.04.5 LTS |
| containerd | 2.4.2 |
| kubeadm | v1.37.4 |
| kubelet | v1.37.4 |
| kubectl | v1.37.4 |
| Swap | Disabled |
| Kernel modules | `overlay`, `br_netfilter` loaded |
| IPv4 forwarding | Enabled |
| Bridge netfilter | Required IPv4 and IPv6 parameters enabled |
| Container runtime CRI | Validated operational |
| Kubernetes package holds | Applied to kubeadm, kubelet and kubectl |

The configured Kubernetes package repository uses the Kubernetes 1.37 minor-version channel, as recorded in `versions.env`.

## 6. Planned cluster components

The following components are part of the intended DEV cluster build. They are **planned**, not yet installed or validated as part of a running cluster.

| Component | Intended responsibility | Status |
|---|---|---|
| Calico | Kubernetes Pod networking and network policy | Installed; all Tigera status components available |
| MetalLB | LoadBalancer IP allocation for bare-metal/on-premises services | Pending |
| Longhorn | Distributed persistent block storage | Pending |
| Gateway API | Kubernetes north-south traffic routing API | Pending |
| Envoy Gateway | Gateway API implementation and data plane | Pending |

Additional platform services may be documented in their own component documents when their design and installation stages begin.

## 7. Topology diagram

```text
                  DEV Kubernetes Cluster
                  Node network: 10.11.119.0/24

                         Control Plane
                       k8s-dev-master
                         10.11.119.2
                              |
                 +------------+------------+
                 |                         |
             Worker 1                  Worker 2
           k8s-dev-w1                k8s-dev-w2
           10.11.119.3               10.11.119.4
```

This is a single-control-plane topology. It does not provide control-plane high availability. If the control-plane VM is unavailable, the Kubernetes API and control-plane management functions will be unavailable until it is restored. Existing workloads on workers may continue running, depending on the failure and workload state.

## 8. Current implementation status

| Stage | Status |
|---|---|
| VM hostnames and static IP configuration | Completed |
| Node prerequisite bootstrap on control plane | Completed |
| Node prerequisite bootstrap on worker 1 | Completed |
| Node prerequisite bootstrap on worker 2 | Completed |
| Post-reboot validation of all three nodes | Completed |
| Initial `kubeadm init` on control plane | Completed on 2026-12-09 using `192.168.0.0/16`; reset due to overlap |
| Reset and corrected control-plane initialization | Completed on 2026-12-09 using `172.20.0.0/16` |
| kubectl administrator configuration | Recreated; API access verified |
| Calico installation and Pod network validation | Completed on 2026-12-09; control plane Ready and Tigera components healthy |
| Worker 1 and worker 2 join | Completed on 2026-12-09; both nodes Ready |
| Three-node Kubernetes readiness validation | Completed on 2026-12-09; all three nodes Ready |
| MetalLB, Longhorn and Gateway API components | Not started |

**Observed implementation state (2026-12-09):** the first kubeadm initialization used `192.168.0.0/16` and was reset after identifying its overlap with the Windows Wi-Fi subnet `192.168.254.0/23`. The control plane was successfully reinitialized with Pod CIDR `172.20.0.0/16`. Calico v3.33.1 was installed and all Tigera status components reported Available, not Progressing, and not Degraded. Both workers joined successfully. Final validation with `kubectl get nodes -o wide` showed `k8s-dev-master` at `10.11.119.2`, `k8s-dev-w1` at `10.11.119.3`, and `k8s-dev-w2` at `10.11.119.4`, all in Ready state on Kubernetes `v1.37.4`. Calico node agents were Running and Ready on all three nodes.

## 9. Build sequence

The DEV cluster will be implemented in this order:

1. Verify that the selected Pod CIDR does not overlap with existing routed or VPN networks.
2. Initialize the control plane with `kubeadm init` using the values in `docs/setup/control-plane-init.md`.
3. Configure `kubectl` access for cluster administration.
4. Install Calico with the selected Pod CIDR and validate Pod networking. **Completed on 2026-12-09.**
5. Join `k8s-dev-w1` and `k8s-dev-w2` using the generated kubeadm join command. **Completed on 2026-12-09.**
6. Validate node readiness and cluster DNS/networking. **Three-node Ready validation completed on 2026-12-09.**
7. Install and validate MetalLB after selecting a non-conflicting address pool.
8. Install and validate Longhorn.
9. Configure Gateway API and deploy Envoy Gateway.
10. Record actual configuration, validation output, and deviations in the relevant setup documents.

The control-plane initialization and worker-join procedure is documented in [`docs/setup/control-plane-init.md`](../setup/control-plane-init.md).

Each implementation stage should have its own setup document under `docs/setup/` or `docs/components/`.

## 10. Documentation maintenance

Update this document when an architectural decision changes, such as node roles, IP addresses, network CIDRs, control-plane endpoint, or component selection.

Record implementation commands and detailed troubleshooting in the relevant setup or component document rather than turning this topology document into a command log.
