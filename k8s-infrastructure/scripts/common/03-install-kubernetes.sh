
#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    echo "[KUBERNETES] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

# Root privilege check
if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script as root or using sudo."
fi

# Detect Ubuntu
source /etc/os-release

if [[ "$ID" != "ubuntu" ]]; then
    fail "Ubuntu is required."
fi

case "$VERSION_ID" in
    "22.04"|"24.04") ;;
    *)
        fail "Unsupported Ubuntu version: $VERSION_ID"
        ;;
esac

# Locate repository root
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"

# Load Kubernetes version
if [[ ! -f "$REPO_ROOT/versions.env" ]]; then
    fail "versions.env not found."
fi

source "$REPO_ROOT/versions.env"

if [[ ! "${KUBERNETES_MINOR_VERSION:-}" =~ ^[0-9]+\.[0-9]+$ ]]; then
    fail "Invalid KUBERNETES_MINOR_VERSION."
fi

log "Installing Kubernetes ${KUBERNETES_MINOR_VERSION} packages."

# Install repository signing key
install -m 0755 -d /etc/apt/keyrings

curl -fsSL \
    "https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR_VERSION}/deb/Release.key" \
    | gpg --dearmor --yes \
        -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

chmod 0644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

# Add Kubernetes apt repository
cat > /etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR_VERSION}/deb/ /
EOF

# Install Kubernetes components
apt-get update

apt-get install -y \
    kubelet \
    kubeadm \
    kubectl

# Prevent unattended upgrades
apt-mark hold kubelet kubeadm kubectl

# Enable kubelet
systemctl enable kubelet

log "Kubernetes installation completed."

echo
log "Installed versions:"

kubelet --version
kubeadm version -o short
kubectl version --client

log "Kubernetes packages are held."

