# Kubernetes Monitoring

## Scope and architecture

This guide records the DEV deployment and the PROD monitoring deployment/recovery state for Prometheus and Grafana using the Prometheus Community `kube-prometheus-stack` Helm chart.

The chart installs the Prometheus Operator, Prometheus, Alertmanager, Grafana, node-exporter, and kube-state-metrics. Metrics Server is a separate Kubernetes Metrics API component and is not part of this stack. It is intentionally not included because the current monitoring requirement is covered by Prometheus and Grafana; Metrics Server is only needed for consumers such as `kubectl top` and the resource-metrics API used by HPA.

This repository is an infrastructure configuration and record. It is not a GitOps application repository and must not be registered as an Argo CD application source. Monitoring is installed as a separate infrastructure stage.

## Version and environment configuration

| Setting | DEV | PROD |
|---|---|---|
| Helm chart | `kube-prometheus-stack` | `kube-prometheus-stack` |
| Chart version | `KUBE_PROMETHEUS_STACK_CHART_VERSION` in `versions.env` | Same pinned chart version |
| Values file | `config/dev/monitoring/values.yaml` | `config/prod/monitoring/values.yaml` |
| Namespace | `monitoring` | `monitoring` |
| StorageClass | `longhorn` | Prometheus: `longhorn-monitoring` (one replica); Grafana/Alertmanager: `longhorn` (three replicas) |
| Service exposure | ClusterIP only | ClusterIP only |

The same chart version is used as a starting baseline in both clusters. Review the chart's Kubernetes compatibility and release notes before future upgrades.

## DEV configuration and deployment record

DEV values are maintained in `config/dev/monitoring/values.yaml`.

| Component | PVC request | Retention / purpose |
|---|---:|---|
| Prometheus | 5Gi | 3 days of metrics |
| Grafana | 1Gi | Dashboards and Grafana state |
| Alertmanager | 1Gi | Alertmanager state |
| **Total requested capacity** | **7Gi** | Before Longhorn replication |

The DEV Longhorn StorageClass uses the existing three-node Longhorn deployment. Each DEV node has a separate 50 GB disk assigned for Longhorn. Longhorn replica placement and replica count determine physical disk consumption; PVC requests are not the total physical capacity consumed. Check Longhorn's actual free capacity and volume placement before changing PVC sizes.

The following kubeadm control-plane component scrapes are disabled because their local-only metrics endpoints are not exposed to Prometheus Pods:
- etcd
- kube-controller-manager
- kube-scheduler

Node Exporter and kube-state-metrics are enabled with chart defaults. Services remain ClusterIP. No LoadBalancer, Gateway, ingress, or public endpoint is configured. Resource requests and limits were intentionally not set in the initial DEV configuration because node resource capacity had not been established.

### DEV deployment status (2026-12-22)

**Deployed and verified in DEV.** Helm release `kube-prometheus-stack`, namespace `monitoring`, chart version `96.9.1`, revision `2`, status `deployed`.

The initial install attempt timed out while the cluster was experiencing an I/O stall. The Kubernetes resources continued running, but Helm recorded revision 1 as failed. After the cluster recovered, the same chart and committed values were applied with `helm upgrade --install` without `--wait`; Helm recorded revision 2 as deployed. No uninstall or manual PVC deletion was performed.

Verification recorded:
- Grafana Pod: 3/3 Ready, zero restarts at the final check.
- Prometheus Pod: 2/2 Ready.
- Alertmanager Pod: 2/2 Ready.
- Prometheus Operator: 1/1 Ready.
- kube-state-metrics: 1/1 Ready.
- node-exporter: 1/1 Ready on each of the three DEV nodes.
- Prometheus, Grafana, and Alertmanager PVCs: Bound to Longhorn (5Gi, 1Gi, and 1Gi respectively).
- All monitoring Services: ClusterIP; no external IPs.

The I/O stall caused multiple workload restarts during the initial deployment. The Grafana Pod was subsequently recreated by the successful Helm upgrade and reached 3/3 Ready with zero restarts. The transient incident is recorded as deployment context, not as evidence of a monitoring-stack defect.

### DEV installation or reconciliation

Run from the repository root with the DEV Kubernetes context selected. Confirm the context and storage class before changing anything:

```bash
kubectl config current-context
kubectl get nodes -o wide
kubectl get storageclass
```

Load the version pin:

```bash
set -a
source versions.env
set +a
```

Install or reconcile the release:

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

helm upgrade --install kube-prometheus-stack \
  prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace \
  --version "${KUBE_PROMETHEUS_STACK_CHART_VERSION}" \
  --values config/dev/monitoring/values.yaml
```

The command intentionally omits `--wait`. Helm returns after submitting the release rather than waiting for every workload to become Ready. Verify readiness explicitly with Kubernetes:

```bash
helm status kube-prometheus-stack -n monitoring
kubectl get pods,pvc -n monitoring
kubectl get svc -n monitoring
kubectl get prometheus,alertmanager -n monitoring
```

Do not repeatedly retry Helm during a node or storage I/O incident. Inspect the Helm release status and Kubernetes events first. If using `--wait` for a future deployment, select a realistic positive timeout based on image-pull and storage performance; Helm does not provide an unlimited timeout.

### DEV access

All services are ClusterIP. For local Grafana access:

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80
```

Open `http://127.0.0.1:3000` from the machine running the port-forward. If binding to `0.0.0.0` is explicitly required to allow access from another trusted machine, restrict network access to TCP 3000 because the listener will bind on all interfaces. Retrieve the generated Grafana admin password from the chart-created Secret only in a secure local terminal. Do not commit credentials or print them into shared logs.

## PROD configuration and deployment record

PROD monitoring was cleaned up on 2026-12-22 after repeated Prometheus volume scheduling failures. The replacement design avoids persistent storage for Prometheus and Alertmanager. Only Grafana retains a PVC.

The PROD configuration is maintained separately in `config/prod/monitoring/values.yaml`.

| Component | Persistent storage | Configuration / purpose |
|---|---|---|
| Prometheus | None (ephemeral) | One replica, 3-day retention while running |
| Alertmanager | None (ephemeral) | One replica; silences and notification state are not retained across Pod recreation |
| Grafana | 1Gi PVC | Uses the cluster-default `longhorn` StorageClass (three replicas) to preserve dashboards and Grafana state |

Prometheus and Alertmanager do not request PVCs. Their local data is ephemeral and can be lost when their Pods are recreated or rescheduled. Prometheus therefore starts collecting a new metrics history after such a loss; its configured 3-day retention applies only to data that remains in its active storage. Alertmanager may lose silences and notification deduplication/grouping state after recreation.

Grafana remains persistent because its dashboards and locally stored configuration should survive Pod replacement. Its PVC uses the existing cluster-default `longhorn` StorageClass. No monitoring-specific StorageClass is required, and the cluster-wide Longhorn StorageClass policy is not changed.

### PROD storage scheduling incident (2026-12-22)

The earlier design requested a 5Gi Prometheus PVC with two Longhorn replicas. Longhorn marked the volume `faulted` and `detached` with:

```text
ReplicaSchedulingFailure: precheck new replica failed: insufficient storage
```

Reducing the claim to 4Gi and one replica did not resolve the scheduling failure. Longhorn reported the same insufficient-storage error. The node disk status showed approximately 20Gi already scheduled per node against a schedulable limit of approximately 20.56Gi, despite approximately 28.4Gi of physically available space.

The Prometheus and Alertmanager PVCs and the failed Prometheus volume were subsequently removed. The Grafana PVC was also removed during the monitoring-stack cleanup. Four unrelated Longhorn volumes remained healthy and were not touched.

The selected design removes Prometheus and Alertmanager PVC requirements instead of changing Longhorn disk reservations or global storage settings. Grafana remains the only monitoring component requiring persistent Longhorn storage.

### PROD installation and reconciliation

Run from the repository root with the PROD Kubernetes context selected:

```bash
kubectl config current-context
kubectl get storageclass
```

Load the pinned chart version and install or reconcile the release:

```bash
set -a
source versions.env
set +a

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

helm upgrade --install kube-prometheus-stack \\
  prometheus-community/kube-prometheus-stack \\
  --namespace monitoring \\
  --create-namespace \\
  --version "${KUBE_PROMETHEUS_STACK_CHART_VERSION}" \\
  --values config/prod/monitoring/values.yaml
```

No monitoring-specific StorageClass needs to be applied. The command intentionally omits `--wait`; inspect Helm status, Pods, PVCs, Longhorn volumes, and readiness explicitly:

```bash
helm status kube-prometheus-stack -n monitoring
kubectl get pods,pvc -n monitoring
kubectl get prometheus,alertmanager -n monitoring
kubectl get volumes.longhorn.io -n longhorn-system
```

Expected storage outcome: one 1Gi Grafana PVC using `longhorn`; no Prometheus or Alertmanager PVCs. Do not change global Longhorn storage thresholds or touch unrelated workload volumes as part of this monitoring configuration.

## Metrics collection and Kubernetes Metrics API

Prometheus and Grafana provide monitoring, historical time series, dashboards, and alert evaluation. The Kubernetes Metrics API used by `kubectl top nodes`, `kubectl top pods`, and resource-metrics consumers such as HPA is provided by Metrics Server, which is separate from this chart.

Metrics Server is intentionally not deployed in either environment as part of this monitoring baseline. Add it only if a requirement for the Kubernetes Metrics API emerges.

## Alerting status

The chart includes Prometheus alert rules and Alertmanager. The deployment does not yet define a production notification receiver or validate delivery to email, chat, or a webhook. Alert rules, severity thresholds, routing, inhibition, and notification credentials require a separate reviewed configuration. Do not assume that a running Alertmanager means notifications are reaching an operator.

## Additional monitoring work

- Verify Prometheus Targets in the Prometheus UI and confirm expected node and Kubernetes scrape targets are UP.
- Review the supplied Kubernetes and node-exporter Grafana dashboards.
- Configure and test alert rules and a notification receiver without committing credentials.
- Inspect the Argo Rollouts metrics Service in namespace `argo-rollouts`, confirm its labels and endpoints, then add a ServiceMonitor if required. The initial monitoring configuration does not claim Argo Rollouts metrics are already scraped.
- Consider Longhorn-specific metrics and dashboards after confirming the Longhorn metrics endpoint and scrape configuration.
- Review storage capacity, retention, and resource requests/limits as actual cluster utilization becomes available.
