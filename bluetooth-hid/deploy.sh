#!/usr/bin/env bash
# deploy.sh — Install Bluetooth page-scan workaround
# Usage: sudo ./deploy.sh
#
# Installs a udev rule that immediately sets connectable mode whenever
# a Bluetooth adapter (hci*) appears. This is more precise than a blind
# systemd timer because it fires on the exact kernel event.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=== Bluetooth page-scan workaround deploy ==="
echo ""

# --- Install udev rule (preferred) ---
echo "[1/3] Installing udev rule..."
UDEV_DST="/etc/udev/rules.d/99-bt-pscan.rules"
sudo cp "${SCRIPT_DIR}/99-bt-pscan.rules" "$UDEV_DST"
echo "  → $UDEV_DST"
echo ""

# --- Reload udev ---
echo "[2/3] Reloading udev rules..."
sudo udevadm control --reload-rules
echo ""

# --- Trigger for existing adapter ---
echo "[3/3] Triggering udev for existing adapters..."
sudo udevadm trigger --subsystem-match=bluetooth --action=add
echo ""

# --- Verify ---
echo "=== Verification ==="
echo "udev rule installed:"
ls -l "$UDEV_DST"
echo ""
echo "Current adapter connectable state:"
sudo btmgmt info | grep -i connectable || true
echo ""
echo "Done. The rule will auto-activate on every future Bluetooth adapter appearance."
