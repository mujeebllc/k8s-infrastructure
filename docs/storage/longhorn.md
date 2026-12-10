# Longhorn (DEV)

## Purpose

Longhorn provides persistent block volumes for Kubernetes workloads. It provisions PersistentVolumes through CSI and synchronously replicates volume data across nodes.

DEV has three Kubernetes nodes, so the planned default replica count is three. This consumes storage on all three nodes for each volume and requires enough free capacity on each eligible node.

## Version and installation method

- Longhorn chart/application: `1.13.0`
- Installation: Helm 3
- Namespace: `longhorn-system`
- Helm values: `config/dev/longhorn-values.yaml`

The cluster Kubernetes version is v1.37.4, which meets Longhorn 1.13's Kubernetes v1.34+ requirement.

## Node prerequisites

Run on **all three nodes** (`k8s-dev-master`, `k8s-dev-w1`, `k8s-dev-w2`):

```bash
sudo apt-get update
sudo apt-get install -y open-iscsi nfs-common
sudo systemctl enable --now iscsid
systemctl is-active iscsid
iscsiadm -V
```

Longhorn requires the iSCSI userspace tools and running `iscsid` service. `nfs-common` provides NFSv4 client support for RWX volumes and NFS backup targets. The `dm_crypt` kernel module must be loaded and configured to load at boot. If the nodes do not use device-mapper multipath storage, disable `multipathd` and its socket to avoid Longhorn's multipath detection issue:

```bash
sudo modprobe dm_crypt
echo dm_crypt | sudo tee /etc/modules-load.d/longhorn.conf
sudo systemctl disable --now multipathd.service
sudo systemctl disable --now multipathd.socket
```

Do not disable multipath services on hosts that intentionally use multipath storage. Verify `lsmod | grep dm_crypt` and `systemctl is-active multipathd` on every node.

Check the node storage layout before enabling Longhorn disks:

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
df -h /
findmnt -o TARGET,PROPAGATION /var/lib/kubelet
```

The configured data path is `/var/lib/longhorn/` on each node. This uses the filesystem containing that directory, normally the VM's root disk unless a separate filesystem is mounted there. Confirm capacity and disk placement before enabling Longhorn on nodes. Do not format or repartition any disk as part of this procedure.

Also ensure the required utilities are present on every node: `bash`, `curl`, `findmnt`, `grep`, `awk`, `blkid`, and `lsblk`. Longhorn requires mount propagation support; inspect the `findmnt` output and resolve any mount-propagation issue before installation.

## Install with Helm

Run from the repository root on the control-plane node:

```bash
helm repo add longhorn https://charts.longhorn.io
helm repo update

kubectl create namespace longhorn-system

source versions.env
helm install longhorn longhorn/longhorn \
  --namespace longhorn-system \
  --version "${LONGHORN_CHART_VERSION}" \
  --values config/dev/longhorn-values.yaml \
  --wait \
  --timeout 15m
```

The values file includes tolerations for the control-plane `NoSchedule` taint, allowing Longhorn Manager to run on all three DEV nodes. It also sets the Longhorn node taint-toleration setting. This cluster intentionally retains the control-plane taint. For a fresh installation, ensure the previous release and Longhorn CRDs have been cleanly removed before creating the namespace. If an installation fails, inspect and resolve the Helm release state rather than repeatedly interrupting Helm or deleting release secrets.

## Enable storage on the nodes

The Helm values set `createDefaultDiskLabeledNodes: true`. This prevents Longhorn from automatically creating default disks on every node before the storage layout has been reviewed.

After confirming that `/var/lib/longhorn/` is the intended storage location and has sufficient free capacity on each node, label all three nodes:

```bash
kubectl label node k8s-dev-master node.longhorn.io/create-default-disk=true
kubectl label node k8s-dev-w1 node.longhorn.io/create-default-disk=true
kubectl label node k8s-dev-w2 node.longhorn.io/create-default-disk=true
```

If dedicated virtual disks are intended, prepare and mount them consistently on all nodes first, then update `defaultDataPath` in the Helm values to the chosen mount path before installation.

## Verify installation

```bash
kubectl get pods -n longhorn-system -o wide
kubectl get daemonset longhorn-manager -n longhorn-system
kubectl get nodes.longhorn.io -n longhorn-system
kubectl get storageclass
kubectl get nodes -L node.longhorn.io/create-default-disk
```

Wait until Longhorn manager, CSI, UI, and related components are healthy. The manager DaemonSet should be 3/3, and all three `nodes.longhorn.io` resources should be Ready and schedulable with their intended disks. Confirm node and disk status in the UI before creating application volumes.

## PVC persistence test

The DEV cluster's storage test used a 2 GiB dynamically provisioned PVC named `longhorn-test-pvc` and a BusyBox Pod named `longhorn-test`.

Create the PVC:

```bash
cat <<'EOF' > /tmp/longhorn-pvc-test.yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: longhorn-test-pvc
  namespace: default
spec:
  accessModes:
    - ReadWriteOnce
  storageClassName: longhorn
  resources:
    requests:
      storage: 2Gi
EOF

kubectl apply -f /tmp/longhorn-pvc-test.yaml
kubectl get pvc longhorn-test-pvc
```

Create a Pod that writes a test file to the mounted volume:

```bash
cat <<'EOF' > /tmp/longhorn-test-pod.yaml
apiVersion: v1
kind: Pod
metadata:
  name: longhorn-test
  namespace: default
spec:
  containers:
    - name: test
      image: busybox:1.36
      command:
        - sh
        - -c
        - echo Longhorn-persistence-verified > /data/test.txt && sleep 36000
      volumeMounts:
        - name: storage
          mountPath: /data
  volumes:
    - name: storage
      persistentVolumeClaim:
        claimName: longhorn-test-pvc
EOF

kubectl apply -f /tmp/longhorn-test-pod.yaml
kubectl wait --for=condition=Ready pod/longhorn-test --timeout=180s
kubectl exec longhorn-test -- cat /data/test.txt
```

To validate persistence across Pod recreation, delete and recreate the Pod without deleting the PVC:

```bash
kubectl delete pod longhorn-test
kubectl apply -f /tmp/longhorn-test-pod.yaml
kubectl wait --for=condition=Ready pod/longhorn-test --timeout=180s
kubectl exec longhorn-test -- cat /data/test.txt
```

The expected output is `Longhorn-persistence-verified`. This test passed on DEV: the PVC reached `Bound`, the Pod mounted the volume, and the file remained after Pod recreation.

Clean up the test resources when finished:

```bash
kubectl delete pod longhorn-test
kubectl delete pvc longhorn-test-pvc
```

Deleting this test PVC also deletes its dynamically provisioned Longhorn volume because the StorageClass reclaim policy is `Delete`.

## Important operational notes

- Three replicas provide one replica per node in this three-node DEV cluster, but do not replace backups.
- A volume with three replicas uses approximately three times its requested capacity across the cluster.
- Longhorn stores data on the configured node filesystem. Monitor free space on every node.
- The default StorageClass is configured as `longhorn` and becomes the cluster default.
- The reclaim policy is `Delete`; deleting a PVC normally deletes its dynamically provisioned volume. Use `Retain` for workloads that require manual data-retention handling.
- Do not treat a successful Helm installation as storage validation. Verify node disks, PVC binding, Pod mount, and data persistence.

## DEV deployment status

**Deployed and persistence-tested.** Longhorn chart `1.13.0` is installed in `longhorn-system` using the committed DEV values. The manager DaemonSet is 3/3 Ready; all three Longhorn Node resources are Ready and schedulable; the CSI components, engine images, instance managers, and UI are Running. The `longhorn` StorageClass is the default.

A 2 GiB PVC was dynamically provisioned and reached `Bound`. A test Pod wrote `Longhorn-persistence-verified` to the mounted volume. After deleting and recreating the Pod while retaining the PVC, the same file content was readable. This validates persistence across Pod recreation. Node-failure recovery and backup/restore have not been tested.
