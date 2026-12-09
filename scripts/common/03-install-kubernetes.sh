#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    echo "[KUBERNETES] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script as root or using sudo."
fi

source /etc/os-release

if [[ "$ID" != "ubuntu" ]]; then
    fail "Ubuntu is required."
fi

case "$VERSION_ID" in
    "22.04"|"24.04") ;;
    *) fail "Unsupported Ubuntu version: $VERSION_ID" ;;
esac

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"

if [[ ! -f "$REPO_ROOT/versions.env" ]]; then
    fail "versions.env not found at $REPO_ROOT/versions.env"
fi

# shellcheck source=/dev/null
source "$REPO_ROOT/versions.env"

if [[ ! "${KUBERNETES_MINOR_VERSION:-}" =~ ^[0-9]+\.[0-9]+$ ]]; then
    fail "Invalid KUBERNETES_MINOR_VERSION. Expected format: 1.xx"
fi

PACKAGE_VERSION="${KUBERNETES_PACKAGE_VERSION:-}"

log "Using Kubernetes v${KUBERNETES_MINOR_VERSION} package repository."

install -m 0755 -d /etc/apt/keyrings
curl -fsSL \
    "https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR_VERSION}/deb/Release.key" \
    | gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

chmod 0644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

cat > /etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR_VERSION}/deb/ /
EOF

export DEBIAN_FRONTEND=noninteractive
apt-get update

if [[ -n "$PACKAGE_VERSION" ]]; then
    log "Installing exact Kubernetes package version: $PACKAGE_VERSION"

    for package in kubelet kubeadm kubectl; do
        if ! apt-cache madison "$package" | awk -v wanted="$PACKAGE_VERSION" '$3 == wanted { found=1 } END { exit !found }'; then
            fail "Pinned package version $PACKAGE_VERSION is unavailable for $package."
        fi
    done

    apt-get install -y \
        "kubelet=${PACKAGE_VERSION}" \
        "kubeadm=${PACKAGE_VERSION}" \
        "kubectl=${PACKAGE_VERSION}"
else
    log "No exact package version configured. Installing the latest available patch in the selected minor repository."
    apt-get install -y kubelet kubeadm kubectl
fi

apt-mark hold kubelet kubeadm kubectl
systemctl enable kubelet

log "Kubernetes installation completed."
echo
log "Installed package versions:"
dpkg-query -W -f='${Package} ${Version}\n' kubelet kubeadm kubectl

log "Kubernetes packages are held."
