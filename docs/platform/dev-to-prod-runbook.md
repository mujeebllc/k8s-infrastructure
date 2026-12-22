# DEV-to-PROD Infrastructure Rollout Guide

## 1. Operating model

DEV is the reference implementation. Infrastructure components, configuration patterns, installation procedures, and operational checks are established and validated in DEV first. PROD follows the approved architecture and tested procedures after a production-readiness review.

The clusters remain independent:
- DEV is used to implement, configure, test, and validate changes.
- PROD receives the approved configuration after review.
- A successful DEV deployment is evidence for the design, not automatic production approval.
- PROD requires its own node names, addresses, CIDRs, storage, certificates, DNS, access controls, capacity, and backup targets.

This repository is an infrastructure configuration and documentation record. It is not an Argo CD GitOps application repository. Do not register it with either cluster's Argo CD.

## 2. Target architecture in both clusters

| Layer | DEV | PROD target |
|---|---|---|
| Kubernetes | kubeadm cluster | Separate kubeadm cluster |
| Runtime | containerd | containerd |
| CNI | Calico | Calico |
| LoadBalancer | MetalLB | MetalLB with PROD-only pool |
| Persistent storage | Longhorn | Longhorn sized for production |
| Gateway | Gateway API + Envoy Gateway | Same API/implementation, production TLS and listeners |
| Secret manager | Vault | Separate Vault deployment and storage |
| Secret synchronization | ESO | Separate ESO installation and Vault auth |
| Application delivery | Argo CD | Separate Argo CD installation |

The component roles and procedures are intended to be consistent, but installations, identities, endpoints, credentials, and data are not shared between clusters.

### Secret and delivery flow

~~~text
Cluster-local Vault KV v2
        |
        | Kubernetes auth using cluster-local ServiceAccount
        v
Cluster-local External Secrets Operator
        |
        | ClusterSecretStore + ExternalSecret
        v
Kubernetes Secret in workload namespace
        |
        v
Application Pod

Argo CD applies application manifests and ExternalSecret resources.
ESO creates and refreshes the resulting Kubernetes Secrets.
~~~

Argo CD does not need to manage Vault or ESO for their integration to work. Argo CD can manage application ExternalSecret resources later. ESO owns the generated Kubernetes Secret.

If Argo CD later needs private Git repository credentials, those credentials can be stored in that cluster's Vault and synchronized by that cluster's ESO into the argocd namespace using Argo CD's supported repository Secret format. This is a separate integration and is not currently configured in DEV or PROD.

## 3. Environment separation

Never copy these from DEV into PROD:
- Vault initialization output, unseal shares, root/admin tokens, or recovery material.
- Vault data, KV secret values, Kubernetes auth tokens, or generated Kubernetes Secrets.
- Cluster certificates, kubeconfigs, ServiceAccount tokens, or kubeadm join tokens.
- DEV LoadBalancer IP pools, node IPs, hostnames, CIDRs, DNS names, or TLS private keys.
- DEV application credentials or Argo CD credentials.

Reuse the configuration pattern, not secret material. Initialize PROD Vault independently. Configure PROD Kubernetes auth against the PROD API server and bind the PROD ESO ServiceAccount in the PROD namespace. Use separate Vault policies, auth roles, and production secret paths.

Do not reuse DEV's Vault role trust relationship in PROD. PROD Vault must validate tokens issued by the PROD Kubernetes API server.

## 4. Current status

### DEV: implemented and verified

As of 2026-12-10:
- DEV Kubernetes cluster is operational with three Ready nodes.
- Vault is installed in namespace vault, using one-node integrated Raft and a Longhorn-backed 4Gi PVC. It is initialized and unsealed. This is a lab topology, not production HA.
- ESO 2.15.0 is installed in namespace external-secrets; its controller, certificate controller, webhook, and CRDs were verified.
- Vault KV v2 is enabled at mount secret/.
- Vault Kubernetes auth is enabled at kubernetes/.
- Vault role eso-role is bound to ServiceAccount external-secrets in namespace external-secrets, with audience vault.
- ClusterSecretStore vault-backend points to http://vault.vault.svc:8200, KV v2 mount secret, Kubernetes auth mount kubernetes, role eso-role.
- The Vault-to-ESO end-to-end smoke test passed. Its temporary ExternalSecret, generated Secret, and Vault test value were removed afterwards.
- Argo CD v3.6.3 is installed in namespace argocd; all seven Pods were verified Ready. The initial admin password was changed. No Applications or Git repositories are configured.
- Argo Rollouts v1.11.0 is installed in namespace argo-rollouts; its controller Pod and five CRDs were verified on 2026-12-22. Application Rollout resources remain in the separate application GitOps repository.

See [Vault and ESO for DEV](../security/vault-eso.md) and [Argo CD for DEV](./argocd.md) for exact DEV settings and commands.

### PROD: third rebuild deployed; final acceptance incomplete

The third PROD build was executed on 2026-12-16 to 2026-12-17. The three nodes are Ready and the platform services through Argo CD are installed. The confirmed inventory remains `k8s-prod-master` (`10.11.119.5`), `k8s-prod-w1` (`10.11.119.6`), and `k8s-prod-w2` (`10.11.119.7`), with node subnet `10.11.119.0/24`, gateway `10.11.119.1`, Pod CIDR `172.21.0.0/16`, Service CIDR `10.112.0.0/12`, and MetalLB pool `10.11.119.246-10.11.119.250`. The third-build execution record and remaining acceptance gates are maintained in the [PROD cluster build guide](./prod-cluster-build.md) and [dated PROD rebuild plan](../operations/prod-rebuild-plan-2026-12-16.md).

This is not final production acceptance. Longhorn PVC/read-write and backup/restore tests were not performed, ESO synchronization was not tested, Vault/ESO use internal HTTP, Gateway DNS/TLS and route restrictions remain pending, Argo CD hardening remains pending, and application workloads have not been restored/accepted. The original etcd incident root cause remains undetermined.

## 5. Production prerequisites

Complete these decisions before installing cluster services:

1. The existing PROD VM topology is one control-plane and two workers. The confirmed hostnames/IPs are `k8s-prod-master` (`10.11.119.5`), `k8s-prod-w1` (`10.11.119.6`), and `k8s-prod-w2` (`10.11.119.7`). This is a single-control-plane design, not control-plane HA.
2. The confirmed node subnet is `10.11.119.0/24` with gateway `10.11.119.1`. Confirm DNS, NTP, routing, firewall rules, and MTU on all three nodes.
3. The selected PROD Pod CIDR is `172.21.0.0/16` and Service CIDR is `10.112.0.0/12`. Confirm they do not overlap with any additional LAN, VPN, data-centre, remote-site, or routed networks before initialization.
4. Reserve a PROD-only MetalLB pool on the node subnet. Do not reuse DEV's `10.11.119.8-10.11.119.12` pool; the PROD pool is not yet selected.
5. Size Longhorn disks and replicas for expected workloads. Confirm dedicated disk paths, capacity, replica placement, failure domains, and backup target. Do not assume the DEV root-disk layout is suitable.
6. Choose PROD DNS names, certificate issuer, TLS trust chain, and Gateway exposure. Production Vault and Argo CD endpoints must use TLS. Keep Vault private to required network paths.
7. Design Vault availability and recovery. A single Raft node has no quorum redundancy. Use a supported multi-node Raft topology (commonly three or five voting nodes, according to availability requirements), reliable persistent storage, documented unseal/auto-unseal operations, audit devices, encrypted off-cluster snapshots, and tested restore procedures.
8. Define Kubernetes RBAC, NetworkPolicies, Vault policies, ESO ServiceAccount permissions, secret rotation, audit retention, monitoring, alerting, and incident recovery.
9. Select and pin versions. DEV-tested versions are a starting point, not automatic production approval. Validate Kubernetes, CNI, Gateway API, Vault, ESO, and Argo CD compatibility before PROD rollout.

Do not onboard production credentials or workloads until TLS, backup/restore, access control, monitoring, and recovery have been tested.

## 6. Ordered rollout procedure

Keep each stage independently verifiable. Record actual results before moving forward.

### Stage 1: Prepare PROD node configuration

1. Review the confirmed values in `config/prod/cluster.env.example` and `config/prod/nodes.env.example`.
2. Confirm the selected Pod/Service CIDRs against all routed/VPN networks and reserve a distinct MetalLB pool before applying any load-balancer configuration.
4. Run the node bootstrap on each PROD VM using the PROD-specific script and configuration. Do not run DEV commands against PROD nodes.
5. Verify host prerequisites, containerd CRI, kernel modules, swap state, DNS, time synchronization, and node-to-node connectivity.

The example files are templates only. They do not configure a cluster by themselves.

### Stage 2: Build and validate Kubernetes

1. Initialize the PROD control plane with kubeadm using the approved stable API endpoint, Pod CIDR, and Service CIDR.
2. Configure Calico using a version and configuration validated for the PROD Kubernetes release.
3. Join worker nodes using short-lived kubeadm join tokens. Never save join tokens in Git.
4. Configure kubeconfig access securely for authorized operators.
5. Verify all nodes Ready, CoreDNS functional, Pod-to-Pod and Service networking functional, and API server /readyz passing.
6. Confirm the PROD cluster context before every subsequent kubectl, Helm, or manifest operation.

### Stage 3: Install storage and network services

1. Install MetalLB using a PROD-only address pool and the L2/BGP mode selected for the actual network.
2. Verify a test LoadBalancer Service receives an address from the PROD pool, then remove the test Service.
3. Install Longhorn with production disk paths, replica count, node selectors, tolerations, and backup target.
4. Verify Longhorn nodes are healthy and schedulable; create a test PVC, write/read data, and verify recovery after Pod rescheduling.
5. Install Gateway API CRDs and Envoy Gateway using compatible pinned versions.
6. Configure production Gateway listeners, DNS, and TLS. Verify routing and certificate validation from an approved client network.

### Stage 4: Install and harden PROD Vault

1. Install Vault in its own namespace (normally vault) using a reviewed PROD Helm values file. Do not copy DEV's single-node values unchanged.
2. Configure TLS for Vault's listener and trusted CA certificates. Keep the service private; expose it only for an approved operational requirement.
3. Configure production persistent storage and a multi-node Raft topology according to the availability design.
4. Initialize PROD Vault once. Securely distribute and store its own unseal/recovery material outside Git and outside the cluster.
5. Unseal or configure the approved auto-unseal mechanism.
6. Configure the audit device and operational monitoring.
7. Enable KV v2 at the selected mount and define a production secret path convention.
8. Enable Kubernetes auth at a distinct mount (for example kubernetes/) and configure it against the PROD API endpoint, CA, and token-review identity.
9. Create a PROD-specific ESO policy restricted to exact production paths. Create a PROD-specific Kubernetes auth role bound only to the PROD ESO ServiceAccount and namespace, with the intended audience and short TTL.
10. Configure encrypted off-cluster Vault snapshots and perform a restore test before storing production application secrets.

Never copy DEV Vault initialization shares, tokens, storage data, or secret values into PROD.

### Stage 5: Install ESO and connect it to PROD Vault

1. Install ESO in namespace external-secrets using the approved pinned chart version and a reviewed PROD values file.
2. Verify the ESO controller, certificate controller, webhook, and CRDs.
3. Apply the least-privilege TokenRequest Role and RoleBinding for the ESO controller ServiceAccount if required by the selected ESO/Vault authentication configuration.
4. Configure Vault TokenReview RBAC for the Vault server identity, as required by the Kubernetes auth configuration.
5. Create a PROD ClusterSecretStore manifest using the PROD Vault internal TLS endpoint, KV v2 mount, Kubernetes auth mount, PROD role, PROD ESO ServiceAccount, and audience.
6. Apply the ClusterSecretStore and wait for Ready=True. Inspect conditions and events if it is not Ready.
7. Create a temporary non-sensitive test value and ExternalSecret in a dedicated test namespace. Verify the resulting Kubernetes Secret exists and has the expected keys without printing values.
8. Delete the temporary ExternalSecret, generated Secret, and Vault test entry. Retain only permanent store and auth configuration.
9. Record the successful test and remove the temporary test manifest from the active configuration set.

The DEV store is named vault-backend. PROD may use the same store name because it is in a separate cluster, but it must point only to PROD Vault and PROD authentication identities.

### Stage 6: Install and secure PROD Argo CD

1. Install Argo CD in namespace argocd using the approved release and a reviewed PROD configuration.
2. Keep the server private by default. Configure the approved TLS-enabled access path, identity provider/SSO where available, RBAC, and admin account controls.
3. Retrieve the initial admin credential securely, complete first login, and change it. Never record credentials in Git.
4. Verify all Argo CD Pods, Services, CRDs, and readiness.
5. Do not register this infrastructure documentation repository as an Argo CD application source.
6. When an application GitOps repository is approved, store its private repository credential in PROD Vault and synchronize it through PROD ESO into namespace argocd using Argo CD's supported repository Secret format. Verify repository connection without displaying the PAT.
7. Configure Applications only after repository access, AppProjects, RBAC, and deployment boundaries have been reviewed.

### Stage 7: Production acceptance

Before onboarding real applications, verify and document:
- All Kubernetes nodes Ready; API server and etcd healthy.
- CNI, DNS, Service routing, MetalLB, Gateway, and TLS operational.
- Longhorn storage healthy, replica placement correct, PVC recovery tested, backup target working.
- Vault initialized, unsealed/auto-unsealed, TLS enforced, audit logging enabled, Raft healthy, snapshots exported off-cluster, restore test successful.
- Vault Kubernetes auth validates PROD identities only.
- ESO authenticates to PROD Vault, ClusterSecretStore Ready, test synchronization successful, and test resources removed.
- Argo CD healthy, secure access and RBAC tested, admin credential changed, and no unintended Applications or repositories configured.
- Monitoring, alerting, log retention, time synchronization, access review, and incident runbooks in place.
- Versions, configuration revisions, test evidence, and rollback steps recorded.

## 7. Configuration promotion lifecycle

1. Make the change in DEV configuration and documentation.
2. Apply it to DEV and test it.
3. Capture exact versions, commands, health checks, and recovery/rollback steps.
4. Review security and operational differences required for PROD.
5. Prepare PROD-specific configuration using the validated pattern. Do not copy DEV addresses, credentials, certificates, storage assumptions, or environment-specific values.
6. Review the PROD diff before applying it to the PROD context.
7. Apply during the approved change window, verify, and update the repository with the actual PROD outcome.

A successful DEV deployment is evidence for the design, not proof of production readiness.

## 8. Context safety

Before any mutating command, explicitly check the current context:

~~~bash
kubectl config current-context
kubectl cluster-info
kubectl get nodes -o wide
~~~

Use separate kubeconfig contexts for DEV and PROD. If possible, use separate operator accounts and least-privilege credentials. Never commit kubeconfig files or credentials.

For operations, explicitly pass the intended context:

~~~bash
kubectl --context <PROD_CONTEXT> get nodes
~~~

Replace placeholders only with values confirmed for the target environment. Never run commands with unresolved placeholders.

## 9. PROD build procedure

Use [the detailed PROD cluster build guide](prod-cluster-build.md) for the confirmed node inventory, ordered installation procedure, and third-build execution record for kubeadm, Calico, MetalLB, Longhorn, Gateway API/Envoy Gateway, Vault, ESO, and Argo CD. Do not treat installed components as production-accepted until the remaining data, security, routing, backup/restore, and application acceptance gates are complete.

## 10. Repository truth policy

- DEV sections record observed and verified DEV state.
- PROD sections remain marked planned until commands have actually been run and output verified.
- Do not document a component as installed merely because a manifest or guide exists.
- Never commit secret values, PATs, unseal keys, Vault tokens, kubeconfigs, join tokens, or generated Kubernetes Secrets.
- Keep this repository as an infrastructure record, not an Argo CD source.
