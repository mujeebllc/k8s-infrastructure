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

Run the appropriate command on each VM after confirming its hostname, static IP, DNS and network configuration.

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

1. Detect supported Ubuntu versions and CPU architecture.
2. Check required commands and package-repository DNS resolution.
3. Disable swap and persist that setting in `/etc/fstab`.
4. Configure required kernel modules and networking parameters.
5. Install containerd and configure the systemd cgroup driver.
6. Verify that the containerd CRI plugin is healthy.
7. Install kubelet, kubeadm and kubectl.
8. Hold Kubernetes packages and validate node prerequisites.

The containerd installer backs up an existing `/etc/containerd/config.toml` before changing its cgroup setting. Review existing custom containerd configuration before running the bootstrap.

## Version Management

- `KUBERNETES_MINOR_VERSION` selects the Kubernetes apt repository.
- `KUBERNETES_PACKAGE_VERSION` optionally pins the exact Debian package version for kubelet, kubeadm and kubectl. Leave it empty to install the latest available patch in that minor repository.
- `CONTAINERD_PACKAGE_VERSION` optionally pins the exact `containerd.io` package version.
- For repeatable DEV and PROD installations, determine the available package versions and set the same pins before bootstrapping either cluster.

To inspect available package versions after configuring the repositories:

```bash
apt-cache madison kubelet kubeadm kubectl
apt-cache madison containerd.io
```

## Infrastructure Guides

- [MetalLB for DEV](docs/networking/metallb.md) (deployed and allocation-tested).
- [Longhorn for DEV](docs/storage/longhorn.md) (deployed; three nodes Ready/schedulable; PVC persistence across Pod recreation verified).
- [Envoy Gateway for DEV](docs/networking/envoy-gateway.md) (deployed; Gateway programmed; internal and external HTTP routing verified; temporary test workload removed).
- [Vault and External Secrets Operator for DEV](docs/security/vault-eso.md) (architecture and deployment plan documented; installation is the next stage).

## Not Yet Implemented

The current scripts do not:

- Initialize the control plane.
- Join worker nodes.
- Install Calico.
- Configure MetalLB.
- Automate Longhorn installation through the node/bootstrap scripts (Longhorn is currently deployed manually using the documented Helm procedure).
- Automate Envoy Gateway installation and Gateway/HTTPRoute configuration through infrastructure scripts (currently deployed manually using the documented Helm and manifest procedures).
- Install cert-manager.
- Install Argo CD.
- Deploy monitoring and logging.

These will be implemented as separate infrastructure stages.

## Important Notes

- Existing hostnames and static IP addresses are preserved.
- Review configuration and existing runtime settings before running scripts.
- Bootstrap scripts require root privileges and internet access to the configured package repositories.
- Node validation checks prerequisites only. It does not prove that a Kubernetes cluster is healthy.
