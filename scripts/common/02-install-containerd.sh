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

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../.." && pwd)"

if [[ -f "$REPO_ROOT/versions.env" ]]; then
    # shellcheck source=/dev/null
    source "$REPO_ROOT/versions.env"
else
    fail "versions.env not found at $REPO_ROOT/versions.env"
fi

ARCH="$(dpkg --print-architecture)"
case "$ARCH" in
    amd64|arm64) ;;
    *) fail "Unsupported architecture: $ARCH" ;;
esac

log "Configuring Docker's official Ubuntu package repository."

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg     -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${VERSION_CODENAME}
Components: stable
Architectures: ${ARCH}
Signed-By: /etc/apt/keyrings/docker.asc
EOF

export DEBIAN_FRONTEND=noninteractive
apt-get update

if [[ -n "${CONTAINERD_PACKAGE_VERSION:-}" ]]; then
    log "Installing pinned containerd.io version: $CONTAINERD_PACKAGE_VERSION"
    apt-get install -y "containerd.io=${CONTAINERD_PACKAGE_VERSION}"
else
    log "Installing the current containerd.io package candidate."
    apt-get install -y containerd.io
fi

install -d -m 0755 /etc/containerd
CONFIG_FILE="/etc/containerd/config.toml"
TEMP_CONFIG="$(mktemp)"
trap 'rm -f "$TEMP_CONFIG"' EXIT

if [[ -f "$CONFIG_FILE" ]]; then
    log "Existing containerd configuration found. Preserving it and backing it up."
    cp -a "$CONFIG_FILE" "${CONFIG_FILE}.backup.$(date +%Y%m%d%H%M%S)"
    cp "$CONFIG_FILE" "$TEMP_CONFIG"
else
    log "No existing configuration found. Generating the containerd default."
    containerd config default > "$TEMP_CONFIG"
fi

# Both containerd 1.x and 2.x default configurations expose this option.
# Replace every false occurrence so the runtime uses the systemd cgroup driver.
if grep -qE '^[[:space:]]*SystemdCgroup[[:space:]]*=' "$TEMP_CONFIG"; then
    sed -i -E         's/^([[:space:]]*SystemdCgroup[[:space:]]*=[[:space:]]*)false/\1true/'         "$TEMP_CONFIG"
else
    fail "SystemdCgroup setting not found in containerd config. No configuration was changed."
fi

if ! grep -qE '^[[:space:]]*SystemdCgroup[[:space:]]*=[[:space:]]*true([[:space:]]*#.*)?$' "$TEMP_CONFIG"; then
    fail "Could not enable SystemdCgroup. Inspect $CONFIG_FILE."
fi

install -o root -g root -m 0644 "$TEMP_CONFIG" "$CONFIG_FILE"

systemctl enable --now containerd
systemctl restart containerd

if ! systemctl is-active --quiet containerd; then
    fail "containerd failed to start."
fi

# The CRI plugin ID differs between containerd 1.x and 2.x.
if ! ctr plugins ls | awk '$2 ~ /cri/ && $NF == "ok" { found=1 } END { exit !found }'; then
    ctr plugins ls || true
    fail "No healthy containerd CRI plugin was found."
fi

if ! containerd config dump 2>/dev/null | grep -qE 'SystemdCgroup[[:space:]]*=[[:space:]]*true'; then
    fail "containerd's effective configuration does not report SystemdCgroup=true."
fi

log "Containerd installed and CRI plugin validated."
log "Installed version: $(containerd --version)"
log "Service status: $(systemctl is-active containerd)"
