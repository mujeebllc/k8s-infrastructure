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
| Pod CIDR | `172.20.0.0/16` |
| Service CIDR | `10.96.0.0/12` |
| Kubernetes version | `v1.37.4` |
| CRI socket | `unix:///run/containerd/containerd.sock` |

The initially selected Pod CIDR (`192.168.0.0/16`) was found to overlap the Windows Wi-Fi network (`192.168.254.0/23`). It must not be used. The revised Pod CIDR is `172.20.0.0/16`. Based on the networks reported so far, this does not overlap the Windows Wi-Fi network (`192.168.254.0/23`), the Proxmox networks (`10.1.14.0/24` and `10.11.119.0/24`), or the Kubernetes Service CIDR (`10.96.0.0/12`). This check covers only the networks disclosed so far; verify any additional VPN, routed, or remote networks before proceeding.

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
  --pod-network-cidr=172.20.0.0/16 \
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

Before applying Calico, confirm that `172.20.0.0/16` is not used by any additional LAN, VPN, or routed network. The original kubeadm initialization used `192.168.0.0/16`, which overlaps the Windows Wi-Fi subnet `192.168.254.0/23`. The initial cluster must therefore be reset and initialized again with `172.20.0.0/16`. Changing only the Calico IP pool is not sufficient because kubeadm was initialized with the old Pod CIDR.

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

Check the default IPv4 pool CIDR in the file. It must be `172.20.0.0/16` to match the Pod CIDR passed to kubeadm. If it differs, edit the file and set the pool CIDR to `172.20.0.0/16` before applying it.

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

## 10. Initial control-plane attempt and Pod CIDR correction (2026-12-09)

The first DEV control-plane initialization completed with `192.168.0.0/16`, which overlaps the Windows Wi-Fi subnet `192.168.254.0/23`. On 2026-12-09, `kubeadm reset` was run on `k8s-dev-master`. The kubelet stopped, the etcd data directory and Kubernetes manifests/PKI were removed, and the old administrator kubeconfig was deleted. The remaining kube-proxy iptables rules were identified during cleanup. The standard CNI binaries in `/opt/cni/bin/` were retained; `/etc/cni/net.d/` contained no active CNI configuration. The node was then reinitialized with the corrected Pod CIDR `172.20.0.0/16`.

The corrected initialization command in Section 4 was run successfully on `k8s-dev-master`. The administrator kubeconfig was recreated at `$HOME/.kube/config` for the `inara` user. The following commands were run:

```bash
kubectl get nodes
kubectl get pods -A
```

Observed state after the corrected initialization (2026-12-09):

| Resource | Observed state |
|---|---|
| API endpoint | `https://10.11.119.2:6443` |
| Control-plane node | `k8s-dev-master`, Kubernetes `v1.37.4`, `NotReady` |
| etcd | Running, 1/1 |
| kube-apiserver | Running, 1/1 |
| kube-controller-manager | Running, 1/1 |
| kube-scheduler | Running, 1/1 |
| kube-proxy | Running, 1/1 |
| CoreDNS | Two pods Pending |

This is the expected pre-CNI state. The control-plane components are running, while the node remains `NotReady` and CoreDNS remains `Pending` until Calico provides Pod networking. The corrected Pod CIDR is `172.20.0.0/16`.

Next action: install Calico v3.33.1 using the procedure in Section 6, with its IPv4 pool set to `172.20.0.0/16`. Do not join workers until Calico is healthy and the control-plane node reports `Ready`.

## 11. Security and operational notes

- Keep `/etc/kubernetes/admin.conf` private. It grants cluster-admin access.
- Do not store bootstrap tokens, private keys, or kubeconfig credentials in Git.
- Do not commit terminal output containing join tokens.
- This topology has one control-plane node and therefore no control-plane high availability.
- Do not use `kubeadm reset` as a routine troubleshooting step. Assess the existing cluster state and the specific failure first.

## 12. Implementation record

Update this document and the architecture topology after each stage is actually completed. Record the reset, corrected initialization, installed Calico release, and observed validation results. Never record bootstrap tokens, join hashes, or kubeconfig contents.

| Stage | Status |
|---|---|
| Initial kubeadm init | Completed with `192.168.0.0/16`; reset because it overlapped the Windows Wi-Fi subnet |
| kubeadm reset and local cleanup | Completed on 2026-12-09; old kubeconfig removed and no active CNI configuration remained |
| Corrected kubeadm init | Completed on 2026-12-09 with Pod CIDR `172.20.0.0/16` |
| kubectl administrator configuration | Recreated for the `inara` user; API access verified |
| Calico installation and Pod network validation | Completed on 2026-12-09; control plane Ready and all Tigera components available |
| Worker 1 join | Completed on 2026-12-09; node Ready |
| Worker 2 join | Completed on 2026-12-09; node Ready |
| Three-node Ready validation | Completed on 2026-12-09; all three nodes Ready |


## 13. Calico installation result (2026-12-09)

Calico Open Source v3.33.1 was installed using the Tigera Operator and the custom resources configured with IPv4 pool CIDR `172.20.0.0/16`.

During initial reconciliation, the Calico webhook pods and other Calico workloads were Pending while the control-plane node was the only registered node. The webhook Service initially had no endpoints. The workloads subsequently scheduled and became Ready without manually changing the control-plane taint.

Final validation on `k8s-dev-master`:

```text
NAME             STATUS   ROLES           VERSION
k8s-dev-master   Ready    control-plane   v1.37.4

TigeraStatus:
apiserver   AVAILABLE=True   PROGRESSING=False   DEGRADED=False
calico      AVAILABLE=True   PROGRESSING=False   DEGRADED=False
goldmane    AVAILABLE=True   PROGRESSING=False   DEGRADED=False
ippools     AVAILABLE=True   PROGRESSING=False   DEGRADED=False
tiers       AVAILABLE=True   PROGRESSING=False   DEGRADED=False
whisker     AVAILABLE=True   PROGRESSING=False   DEGRADED=False
```

All observed pods in `calico-system` were Running and Ready. The `calico-webhooks` Service had two endpoints on port 6443. The control-plane node reported `Ready`.

**State at the time of this Calico validation:** control-plane initialization and Calico installation were complete. The workers were subsequently joined successfully, as recorded below.


## 14. Worker join and three-node validation (2026-12-09)

Both worker nodes joined the DEV cluster using the `kubeadm join` command generated on the control plane. The first attempt on each worker was rejected by the preflight check because the command was run without root privileges. Re-running the generated command with `sudo` succeeded on both workers. No bootstrap token or CA hash is recorded in this document.

Validation was performed on `k8s-dev-master`:

```text
NAME             STATUS   ROLES           VERSION   INTERNAL-IP
k8s-dev-master   Ready    control-plane   v1.37.4   10.11.119.2
k8s-dev-w1       Ready    <none>          v1.37.4   10.11.119.3
k8s-dev-w2       Ready    <none>          v1.37.4   10.11.119.4
```

The Calico node agents were verified Running and Ready on all three nodes:

- `k8s-dev-master`: `calico-node-tkcf7`, 1/1 Running
- `k8s-dev-w1`: `calico-node-948cs`, 1/1 Running
- `k8s-dev-w2`: `calico-node-s22bn`, 1/1 Running

The CSI node driver pods were also Running and Ready on all three nodes. The cluster currently has three registered and Ready nodes. The worker nodes display `<none>` in the ROLES column; this is the default display when no `node-role.kubernetes.io/worker` label has been assigned and does not indicate a join failure.

**Milestone completed:** kubeadm control-plane initialization, Calico v3.33.1 installation, both worker joins, and three-node Ready validation.
