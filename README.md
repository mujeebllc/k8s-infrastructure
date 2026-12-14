# Kubernetes Infrastructure

Infrastructure configuration and implementation records for two kubeadm-based Kubernetes clusters:

- Development (DEV)
- Production (PROD)

This repository documents the infrastructure configuration, commands, verification, and operational decisions. It is not a GitOps deployment repository and must not be connected to Argo CD as an application source.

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

~~~text
k8s-infrastructure/
├── README.md
├── versions.env
├── config/
│   ├── dev/
│   │   ├── argocd/
│   │   ├── cert-manager/
│   │   ├── external-secrets/
│   │   └── ...
│   └── prod/
│       ├── argocd/
│       ├── external-secrets/
│       ├── cluster.env.example
│       └── nodes.env.example
├── docs/
│   └── platform/
│       ├── dev-to-prod-runbook.md
│       └── prod-cluster-build.md
└── scripts/
    ├── common/
    ├── dev/
    └── prod/
~~~

## Node Bootstrap

Run the appropriate command on each VM after confirming its hostname, static IP, DNS and network configuration.

DEV:

~~~bash
sudo bash scripts/dev/setup-node.sh
~~~

PROD:

~~~bash
sudo bash scripts/prod/setup-node.sh
~~~

## Validation

~~~bash
sudo bash scripts/common/04-validate-node.sh
~~~

## Environment rollout model

DEV is the reference implementation: infrastructure changes are installed and validated there first. PROD follows the approved DEV architecture and tested procedures, but uses independent cluster resources, addresses, storage, TLS, Vault initialization material, authentication identities, and secret values. DEV success does not by itself constitute production approval.

## Infrastructure Guides and DEV status

- [DEV cluster topology](docs/architecture/cluster-topology.md).
- [MetalLB for DEV](docs/networking/metallb.md): deployed; LoadBalancer address allocation tested.
- [Longhorn for DEV](docs/storage/longhorn.md): deployed; PVC persistence across Pod recreation verified.
- [Envoy Gateway for DEV](docs/networking/envoy-gateway.md): deployed; Gateway programmed and routing validated.
- [cert-manager for DEV](docs/security/cert-manager.md): v1.21.3 deployed and healthy; DEV self-signed root CA and CA ClusterIssuer configuration is committed for bootstrap validation. Kubernetes 1.37 compatibility remains a DEV-only evaluation and is not approved for PROD.
- [Vault and ESO for DEV](docs/security/vault-eso.md): see the guide for configuration and verification details.
- [Argo CD for DEV](docs/platform/argocd.md): installed; intended to manage later application deployments, not this infrastructure documentation repository.

## Version Management

- Component chart and release versions are recorded in versions.env.
- `CERT_MANAGER_CHART_VERSION` pins cert-manager v1.21.3 for DEV-only compatibility evaluation; it is not production-approved.

## Important Notes

- Review configuration and existing runtime settings before running scripts.
- Do not commit credentials, unseal keys, kubeconfigs, bootstrap tokens, generated private keys, or generated Secret values.
- Cluster components are installed and managed as separate infrastructure stages. Configuration files and documentation record those stages; they are not automatically applied by node bootstrap scripts.
