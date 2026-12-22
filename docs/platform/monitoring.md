# DEV Monitoring

## Scope

This guide defines the initial Prometheus and Grafana monitoring stack for DEV using the Prometheus Community `kube-prometheus-stack` Helm chart. The chart includes the Prometheus Operator, Prometheus, Alertmanager, Grafana, node-exporter, and kube-state-metrics.

This is a DEV configuration only. It is not a record of an installation, and it is not approved as a PROD configuration. Monitoring is installed as a separate infrastructure stage; this repository must not be registered as an Argo CD application source.

## Version and configuration

| Setting | Value |
|---|---|
| Helm chart | `kube-prometheus-stack` |
| Chart version | `KUBE_PROMETHEUS_STACK_CHART_VERSION` in `versions.env` |
| DEV values | `config/dev/monitoring/values.yaml` |
| Namespace | `monitoring` |
| StorageClass | `longhorn` |
| Service exposure | ClusterIP only |

The initial persistent volume claims are:

| Component | PVC request | Retention / purpose |
|---|---:|---|
| Prometheus | 5Gi | 3 days of metrics |
| Grafana | 1Gi | Dashboards and Grafana state |
| Alertmanager | 1Gi | Alertmanager state |
| **Total requested capacity** | **7Gi** | Before Longhorn replication |

Longhorn replica placement and replica count determine physical disk consumption. PVC requests must not be interpreted as the total physical capacity consumed by Longhorn. Each DEV node has a separate 50GB disk assigned for Longhorn; available capacity must still be checked in Longhorn before deployment, including existing PVC usage and replica placement.

All services use ClusterIP. No LoadBalancer, Gateway, ingress, or public endpoint is configured. Resource requests and limits are intentionally not set in this initial configuration because node resource capacity has not yet been established.

The chart's node-exporter and kube-state-metrics components are enabled using chart defaults. Scraping kubeadm control-plane components (etcd, kube-controller-manager, and kube-scheduler) is disabled in this initial configuration because their local-only metrics endpoints are not exposed to Prometheus Pods. This does not change the Kubernetes control-plane configuration.

## Install or reconcile in DEV

First confirm the target context and nodes:

```bash
kubectl config current-context
kubectl get nodes -o wide
kubectl get storageclass
```

Check Longhorn capacity and existing volumes in the Longhorn UI or with the Longhorn node and volume resources before installing. Confirm the `longhorn` StorageClass is available.

Load the version pin from the repository:

```bash
set -a
source versions.env
set +a
```

Install the chart:

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

helm upgrade --install kube-prometheus-stack \
  prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace \
  --version "${KUBE_PROMETHEUS_STACK_CHART_VERSION}" \
  --values config/dev/monitoring/values.yaml \
  --wait \
  --timeout 10m
```

## Verify

```bash
kubectl get pods -n monitoring -o wide
kubectl get services -n monitoring
kubectl get pvc -n monitoring
kubectl get prometheus,alertmanager -n monitoring
```

Confirm the Prometheus, Grafana, and Alertmanager Pods are Ready and all three PVCs are Bound. Confirm the services are ClusterIP and no public-facing Service or Gateway has been created.

For a local Grafana session, use port-forwarding rather than exposing the service:

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80
```

Open `http://127.0.0.1:3000` from the machine running the port-forward. Retrieve the generated Grafana admin password from the chart-created Secret using a secure local terminal. Do not commit credentials or print them into shared logs.

## Metrics API distinction

The Kubernetes Metrics API used by `kubectl top nodes` and `kubectl top pods` is provided by metrics-server. It is separate from Prometheus and is not installed by kube-prometheus-stack. A missing Metrics API does not prevent Prometheus from scraping node-exporter and kube-state-metrics.

## Argo Rollouts metrics

The Argo Rollouts controller exposes a metrics Service in the `argo-rollouts` namespace on port 8090. A dedicated ServiceMonitor can be added after confirming the live Service labels and endpoint in DEV. This initial monitoring change does not assume that Argo Rollouts metrics are already being scraped.

## PROD boundary

Do not apply the DEV values file to PROD. Before a PROD rollout, review retention, PVC sizing, Longhorn replica policy and capacity, resource requests/limits, control-plane scrape requirements, alert routing, authentication, and service access. Record the PROD-specific configuration separately after DEV validation.
