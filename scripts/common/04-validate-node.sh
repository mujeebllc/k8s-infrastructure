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
log "Node identity and network"
hostnamectl --static
ip -brief address
ip route

echo
log "Swap"
if [[ -n "$(swapon --noheadings)" ]]; then
    swapon --show
    fail "Swap is enabled."
fi
log "Swap is disabled."

echo
log "Kernel modules"
for module in overlay br_netfilter; do
    if ! lsmod | awk -v module="$module" '$1 == module { found=1 } END { exit !found }'; then
        fail "Required kernel module is not loaded: $module"
    fi
done
log "overlay and br_netfilter are loaded."

echo
log "Kernel networking parameters"
check_sysctl() {
    local key="$1"
    local expected="$2"
    local actual
    actual="$(sysctl -n "$key")"
    log "$key = $actual"
    [[ "$actual" == "$expected" ]] || fail "$key must be $expected (currently $actual)."
}

check_sysctl net.bridge.bridge-nf-call-iptables 1
check_sysctl net.bridge.bridge-nf-call-ip6tables 1
check_sysctl net.ipv4.ip_forward 1

echo
log "Containerd service and CRI"
systemctl is-active --quiet containerd ||
    fail "containerd is not active."

if [[ ! -S /run/containerd/containerd.sock ]]; then
    fail "Containerd socket not found."
fi

if ! ctr plugins ls | awk '$2 ~ /cri/ && $NF == "ok" { found=1 } END { exit !found }'; then
    ctr plugins ls || true
    fail "Containerd CRI plugin is not healthy."
fi

if ! containerd config dump 2>/dev/null | grep -qE 'SystemdCgroup[[:space:]]*=[[:space:]]*true'; then
    fail "Effective containerd configuration does not use SystemdCgroup=true."
fi
log "containerd and CRI checks passed."

echo
log "Kubernetes binaries and package versions"
for cmd in kubelet kubeadm kubectl; do
    command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is not installed."
done

kubelet --version
kubeadm version -o short
kubectl version --client

echo
log "Kubernetes package holds"
for package in kubelet kubeadm kubectl; do
    if ! apt-mark showhold | grep -Fxq "$package"; then
        fail "$package is not held. Prevent unintended package upgrades."
    fi
done
apt-mark showhold | grep -E '^(kubelet|kubeadm|kubectl)$'

echo
log "Node bootstrap validation completed successfully."
log "This validates node prerequisites only, not cluster health."
