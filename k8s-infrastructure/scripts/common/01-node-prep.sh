
#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    echo "[NODE-PREP] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

# Require root privileges
if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script as root or using sudo."
fi

# Verify supported operating system
source /etc/os-release

if [[ "$ID" != "ubuntu" ]]; then
    fail "Ubuntu is required."
fi

case "$VERSION_ID" in
    "22.04"|"24.04")
        log "Ubuntu $VERSION_ID detected."
        ;;
    *)
        fail "Only Ubuntu 22.04 and 24.04 are supported."
        ;;
esac

export DEBIAN_FRONTEND=noninteractive

# Install required packages
log "Updating package repositories."

apt-get update

log "Installing system dependencies."

apt-get install -y \
    ca-certificates \
    curl \
    gpg \
    apt-transport-https

# Disable swap immediately
log "Disabling swap."

swapoff -a

# Back up fstab before modifying it
if [[ -f /etc/fstab ]]; then

    if [[ ! -f /etc/fstab.k8s-backup ]]; then
        cp /etc/fstab /etc/fstab.k8s-backup
        log "Created /etc/fstab backup."
    fi

    # Comment active swap entries only.
    if ! grep -q 'k8s-swap-disabled' /etc/fstab; then
        sed -i -E \
            '/^[[:space:]]*#/!{
                /^[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+swap[[:space:]]/{
                    s/^/# k8s-swap-disabled /
                }
            }' /etc/fstab
    fi
fi

# Configure kernel modules
log "Configuring kernel modules."

cat > /etc/modules-load.d/k8s.conf <<EOF
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

# Configure networking parameters
log "Configuring Kubernetes networking parameters."

cat > /etc/sysctl.d/99-kubernetes-cri.conf <<EOF
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF

sysctl --system

# Verify swap is disabled
if [[ -n "$(swapon --noheadings)" ]]; then
    fail "Swap is still enabled."
fi

log "Node preparation completed successfully."
