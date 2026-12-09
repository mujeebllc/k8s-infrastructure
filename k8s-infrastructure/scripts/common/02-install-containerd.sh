
#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    echo "[CONTAINERD] $*"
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

# Locate repository root
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"

# Load version configuration
if [[ -f "$REPO_ROOT/versions.env" ]]; then
    source "$REPO_ROOT/versions.env"
fi

ARCH="$(dpkg --print-architecture)"

case "$ARCH" in
    amd64|arm64) ;;
    *) fail "Unsupported architecture: $ARCH" ;;
esac

# Add Docker repository signing key
log "Configuring Docker package repository."

install -m 0755 -d /etc/apt/keyrings

curl -fsSL \
    https://download.docker.com/linux/ubuntu/gpg \
    -o /etc/apt/keyrings/docker.asc

chmod a+r /etc/apt/keyrings/docker.asc

# Configure repository using detected Ubuntu codename
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: ${ARCH}
Signed-By: /etc/apt/keyrings/docker.asc
EOF

# Install containerd
log "Updating package repositories."

apt-get update

if [[ -n "${CONTAINERD_PACKAGE_VERSION:-}" ]]; then
    apt-get install -y \
        "containerd.io=${CONTAINERD_PACKAGE_VERSION}"
else
    apt-get install -y containerd.io
fi

# Generate containerd configuration
log "Generating containerd configuration."

install -d -m 0755 /etc/containerd

containerd config default > /etc/containerd/config.toml

# Enable systemd cgroup driver
if grep -q 'SystemdCgroup = false' /etc/containerd/config.toml; then
    sed -i \
        's/SystemdCgroup = false/SystemdCgroup = true/' \
        /etc/containerd/config.toml
elif ! grep -q 'SystemdCgroup = true' /etc/containerd/config.toml; then
    fail "SystemdCgroup setting not found. Inspect containerd config."
fi

# Enable and start containerd
systemctl enable --now containerd

systemctl restart containerd

if ! systemctl is-active --quiet containerd; then
    fail "containerd failed to start."
fi

log "Containerd installed successfully."
log "Installed version: $(containerd --version)"
log "Service status: $(systemctl is-active containerd)"
