#!/usr/bin/env bash
# fix-autogain.sh — Disable PipeWire autogain by whitelisting system volume in WirePlumber
# Usage: ./fix-autogain.sh

mkdir -p ~/.config/wireplumber/wireplumber.conf.d/
cp "$(dirname "${BASH_SOURCE[0]}")"/51-whitelist-system-volume.conf ~/.config/wireplumber/wireplumber.conf.d/51-whitelist-system-volume.conf
systemctl --user restart wireplumber
