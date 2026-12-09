
#!/usr/bin/env bash

set -Eeuo pipefail

log() {
    echo "[PREFLIGHT] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

# Root privilege check
if [[ "$EUID" -ne 0 ]]; then
    fail "Run this script as root or using sudo."
fi

# Operating system detection
if [[ ! -f /etc/os-release ]]; then
    fail "Cannot identify operating system."
fi

source /etc/os-release

if [[ "$ID" != "ubuntu" ]]; then
    fail "Unsupported operating system: $ID"
fi

# Supported Ubuntu releases
case "$VERSION_ID" in
    "22.04"|"24.04")
        log "Supported Ubuntu version: $VERSION_ID"
        ;;
    *)
        fail "Unsupported Ubuntu version: $VERSION_ID"
        ;;
esac

# CPU architecture detection
ARCH="$(dpkg --print-architecture)"

case "$ARCH" in
    amd64|arm64)
        log "Supported architecture: $ARCH"
        ;;
    *)
        fail "Unsupported architecture: $ARCH"
        ;;
esac

# Required commands
for command in apt-get systemctl hostnamectl getent; do
    if ! command -v "$command" >/dev/null 2>&1; then
        fail "Required command not found: $command"
    fi
done

# DNS connectivity checks
for domain in pkgs.k8s.io download.docker.com; do
    if ! getent ahosts "$domain" >/dev/null 2>&1; then
        fail "DNS resolution failed for $domain"
    fi
done

# Display existing node configuration
log "Hostname: $(hostnamectl --static)"
log "Operating system: $PRETTY_NAME"
log "Kernel: $(uname -r)"
log "Architecture: $ARCH"

log "Preflight checks completed successfully."
