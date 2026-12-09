# DEV Control Plane Initialization and Worker Join

## 1. Scope

This procedure initializes the DEV Kubernetes control plane with kubeadm, configures administrative kubectl access, installs the selected Pod network, and joins the two DEV workers.

It applies only to the DEV cluster:

| Node | Address | Role |
|---|---|---|
| `k8s-dev-master` | `10.11.119.2` | Control plane |
| `k8s-dev-w1` | `10.11.119.3` | Worker |
| `k8s-dev-w2` | `10.11.119.4` | Worker |

## 2. Chosen cluster networking

| Network setting | Value |
|---|---|
| API server advertise address | `10.11.119.2` |
| API server port | `6443` |
| Pod CIDR | `192.168.0.0/16` |
| Service CIDR | `10.96.0.0/12` |
| Kubernetes version | `v1.37.4` |
| CRI socket | `unix:///run/containerd/containerd.sock` |

The Pod CIDR is separate from the node subnet (`10.11.119.0/24`) and the Service CIDR. Before proceeding, verify that `192.168.0.0/16` does not overlap with any routed, VPN, LAN, or other infrastructure network that must communicate with this cluster.

This is a single-control-plane cluster. The API endpoint is the control-plane node address, not a highly available virtual IP or load balancer.

## 3. Preconditions

Before initialization:

- All three nodes have completed bootstrap and post-reboot validation.
- All nodes use Kubernetes v1.37.4 and containerd with the CRI plugin operational.
- Hostnames and static IP addresses are stable.
- The control-plane node can reach both workers over the node network.
- TCP port 6443 will be reachable from both workers.
- The Pod CIDR does not overlap with existing networks.

Run the initialization only on `k8s-dev-master`.

## 4. Initialize the control plane

On `k8s-dev-master`, run:

```bash
sudo kubeadm init \
  --apiserver-advertise-address=10.11.119.2 \
  --pod-network-cidr=192.168.0.0/16 \
  --service-cidr=10.96.0.0/12 \
  --kubernetes-version=v1.37.4 \
  --cri-socket=unix:///run/containerd/containerd.sock
```

Do not rerun `kubeadm init` if it fails or if the terminal disconnects. First inspect the command output and current node state.

On successful completion, kubeadm prints:
- Instructions for configuring kubectl.
- A `kubeadm join` command with a short-lived bootstrap token and CA certificate hash.

Treat the join command as sensitive operational data. Do not commit the token or paste it into repository documentation.

## 5. Configure kubectl for the administrator

On `k8s-dev-master`, run:

```bash
mkdir -p "$HOME/.kube"
sudo cp -i /etc/kubernetes/admin.conf "$HOME/.kube/config"
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"
```

Then verify API access:

```bash
kubectl get nodes -o wide
kubectl get pods -n kube-system -o wide
```

At this point, the control-plane node may show `NotReady` because the Pod network plugin has not yet been installed. This is expected before CNI installation.

## 6. Install the Pod network before joining workers

### Selected release and compatibility

Use **Calico Open Source v3.33.1** with the Tigera Operator. The official Calico requirements currently list Kubernetes 1.37 as tested with Calico 3.33. The official installation flow for Kubernetes 1.36 and later uses the `v3_projectcalico_org.yaml` CRD manifest, followed by the Tigera Operator and Calico custom resources. See the [Calico Kubernetes requirements](https://docs.tigera.io/calico/latest/getting-started/kubernetes/requirements) and [official quickstart](https://docs.tigera.io/calico/latest/getting-started/kubernetes/quickstart).

The node OS is Ubuntu 22.04.5 with kernel 5.15, which meets the documented Linux kernel 5.10-or-later requirement.

### Pre-installation network check

Before applying Calico, confirm that `192.168.0.0/16` is not used by the LAN, VPN, routed networks, or any network that needs to communicate with this cluster. If it overlaps, stop and redesign the Pod CIDR before proceeding. Do not attempt to fix an overlap by changing only the Calico pool after kubeadm has already been initialized.

### Installation procedure

Run these commands on `k8s-dev-master`:

1. Install the Calico v3 CRDs for Kubernetes 1.36 and later:

```bash
kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/v3_projectcalico_org.yaml
```

2. Install the Tigera Operator:

```bash
kubectl create -f https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/tigera-operator.yaml
```

3. Download and inspect the Calico custom resources before applying them:

```bash
curl -LO https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/custom-resources.yaml
grep -n -A5 -B3 'cidr:' custom-resources.yaml
```

Check the default IPv4 pool CIDR in the file. It must be `192.168.0.0/16` to match the Pod CIDR passed to kubeadm. If it differs, edit the file and set the pool CIDR to `192.168.0.0/16` before applying it.

4. Apply the custom resources:

```bash
kubectl create -f custom-resources.yaml
```

5. Monitor the operator-managed Calico installation:

```bash
watch kubectl get tigerastatus
```

Wait for the Calico components to become available and check the workloads:

```bash
kubectl get pods -n calico-system -o wide
kubectl get nodes -o wide
```

Do not join the workers until the Calico installation is healthy and the control-plane node reports `Ready`.

Do not install a second CNI. Kubernetes clusters should use one Pod network provider. Record the actual commands and validation results below after execution.

After Calico is installed, verify the control-plane node becomes Ready:

```bash
kubectl get nodes -o wide
kubectl get pods -n calico-system -o wide
```

The exact Calico namespace and pod names depend on the installation method and release. Validate the actual resources created by the selected installation.

## 7. Join the worker nodes

After Calico is installed and the API server is healthy, use the exact `kubeadm join` command printed by `kubeadm init` on the control plane.

Run that command with `sudo` on each worker:
- `k8s-dev-w1`
- `k8s-dev-w2`

The join command includes a bootstrap token and CA certificate hash generated by the cluster. Never invent or reuse a token from another cluster.

If the token expires before a worker is joined, generate a fresh command on the control plane:

```bash
kubeadm token create --print-join-command
```

Run the newly generated command on the worker that still needs to join.

## 8. Validate the cluster

On the control-plane node:

```bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl cluster-info
```

Expected node inventory after successful joining:

| Node | Expected role |
|---|---|
| `k8s-dev-master` | control-plane |
| `k8s-dev-w1` | worker |
| `k8s-dev-w2` | worker |

All three nodes should eventually report `Ready`. CoreDNS pods should become Running after the Pod network is operational. Investigate any node that remains NotReady before proceeding to MetalLB, Longhorn, or Gateway API.

## 10. Observed control-plane initialization (2026-12-09)

The first DEV control-plane initialization completed successfully on `k8s-dev-master`.

The command used was the one in Section 4, with:

- Advertise address: `10.11.119.2`
- Pod CIDR: `192.168.0.0/16`
- Service CIDR: `10.96.0.0/12`
- Kubernetes version: `v1.37.4`
- CRI socket: `unix:///run/containerd/containerd.sock`

The administrator kubeconfig was installed at `$HOME/.kube/config` for the `inara` user. The following commands completed and returned the results summarized below:

```bash
kubectl get nodes -o wide
kubectl get pods -n kube-system -o wide
kubectl cluster-info
```

Observed state immediately after initialization:

| Resource | Observed state |
|---|---|
| API endpoint | `https://10.11.119.2:6443` reachable through kubectl |
| Control-plane node | `k8s-dev-master`, `10.11.119.2`, Kubernetes `v1.37.4`, status `NotReady` |
| etcd | Running, 1/1 |
| kube-apiserver | Running, 1/1 |
| kube-controller-manager | Running, 1/1 |
| kube-scheduler | Running, 1/1 |
| kube-proxy | Running, 1/1 |
| CoreDNS | Two pods Pending, no Pod IP assigned |

This is the expected pre-CNI state: the control-plane static pods are running, but the node is NotReady and CoreDNS cannot be scheduled with working Pod networking until a CNI plugin is installed. The output from `kubectl cluster-info` confirms the API endpoint; its DNS proxy URL does not mean the CoreDNS pods are Ready.

Next action: install and validate Calico using the selected Pod CIDR. Do not join worker nodes until the Pod network is operational.

## 11. Security and operational notes

- Keep `/etc/kubernetes/admin.conf` private. It grants cluster-admin access.
- Do not store bootstrap tokens, private keys, or kubeconfig credentials in Git.
- Do not commit terminal output containing join tokens.
- This topology has one control-plane node and therefore no control-plane high availability.
- Do not use `kubeadm reset` as a routine troubleshooting step. Assess the existing cluster state and the specific failure first.

## 10. Implementation record

Update this document and the architecture topology after each stage is actually completed. Record the installed Calico release and observed validation results. Until the commands have been run and verified, the stages below remain pending.

| Stage | Status |
|---|---|
| kubeadm init | Completed on `k8s-dev-master` using the documented address, Pod CIDR, Service CIDR, Kubernetes version, and containerd socket |
| kubectl administrator configuration | Completed for the `inara` user; API access verified |
| Calico installation and Pod network validation | Pending; required before workers are joined |
| Worker 1 join | Pending execution |
| Worker 2 join | Pending execution |
| Three-node Ready validation | Pending execution |
