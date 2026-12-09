
# Kubernetes Infrastructure

Infrastructure automation for two kubeadm-based Kubernetes clusters:

- Development (DEV)
- Production (PROD)

## Supported Environment

| Component | Configuration |
|---|---|
| Operating system | Ubuntu 22.04 / 24.04 LTS |
| Architecture | amd64 / arm64 |
| Kubernetes installation | kubeadm |
| Container runtime | containerd |
| CNI | Calico |
| Load balancer | MetalLB |
| Persistent storage | Longhorn |
| Traffic management | Gateway API |
| Gateway implementation | Envoy Gateway |

## Repository Structure

```text
k8s-infrastructure/
├── README.md
├── versions.env
├── config/
│   ├── dev/
│   └── prod/
└── scripts/
    ├── common/
    ├── dev/
    └── prod/
```

## Node Bootstrap

DEV:

```bash
sudo bash scripts/dev/setup-node.sh
```

PROD:

```bash
sudo bash scripts/prod/setup-node.sh
```

## Validation

```bash
sudo bash scripts/common/04-validate-node.sh
```

## Bootstrap Scope

The current scripts:

1. Detect supported Ubuntu versions.
2. Validate node prerequisites.
3. Disable swap.
4. Configure kernel modules and networking.
5. Install containerd.
6. Configure the systemd cgroup driver.
7. Install kubelet, kubeadm and kubectl.
8. Validate the node.

## Not Yet Implemented

The current scripts do not:

- Initialize the control plane.
- Join worker nodes.
- Install Calico.
- Configure MetalLB.
- Install Longhorn.
- Install Gateway API or Envoy Gateway.
- Install cert-manager.
- Install Vault or External Secrets Operator.
- Install Argo CD.
- Deploy monitoring and logging.

These will be implemented as separate infrastructure stages.

## Important Notes

- Existing hostnames and static IP addresses are preserved.
- Review configuration before running scripts.
- Kubernetes package versions are held after installation.
- The Kubernetes minor repository does not guarantee identical patch versions across installation dates.
- Production deployment requires explicit version pinning and testing.
