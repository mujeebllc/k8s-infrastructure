
#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMMON_DIR="$(cd -- "$SCRIPT_DIR/../common" && pwd)"

SCRIPTS=(
    "00-preflight.sh"
    "01-node-prep.sh"
    "02-install-containerd.sh"
    "03-install-kubernetes.sh"
    "04-validate-node.sh"
)

for script in "${SCRIPTS[@]}"; do
    echo
    echo "========================================"
    echo "[PROD] Executing $script"
    echo "========================================"

    bash "$COMMON_DIR/$script"
done

echo
echo "[PROD] Node bootstrap completed."
