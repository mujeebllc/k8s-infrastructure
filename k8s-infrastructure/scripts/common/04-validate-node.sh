
#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    echo "[VALIDATE] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script as root or using sudo."
fi

echo
log "Operating system"
grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release

echo
log "Node identity"
hostnamectl --static

echo
log "Network configuration"
ip -brief address
ip route

echo
log "Swap status"

if [[ -n "$(swapon --noheadings)" ]]; then
    swapon --show
    fail "Swap is enabled."
else
    log "Swap is disabled."
fi

echo
log "Kernel modules"

modprobe overlay
modprobe br_netfilter

lsmod | grep -E '^(overlay|br_netfilter)' || true

echo
log "Kernel networking parameters"

sysctl net.bridge.bridge-nf-call-iptables
sysctl net.bridge.bridge-nf-call-ip6tables
sysctl net.ipv4.ip_forward

echo
log "Containerd service"

systemctl is-active containerd ||
    fail "Containerd is not active."

echo
log "Containerd CRI socket"

if [[ ! -S /run/containerd/containerd.sock ]]; then
    fail "Containerd socket not found."
fi

echo
log "Kubernetes binaries"

for cmd in kubelet kubeadm kubectl; do
    command -v "$cmd" >/dev/null 2>&1 ||
        fail "$cmd is not installed."
done

kubelet --version
kubeadm version -o short
kubectl version --client

echo
log "Kubernetes package holds"

apt-mark showhold |
    grep -E '^(kubelet|kubeadm|kubectl)$' || true

echo
log "Node validation completed successfully."

log "This validates node preparation only, not Kubernetes cluster health."
