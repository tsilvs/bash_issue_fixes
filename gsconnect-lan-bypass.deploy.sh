#!/usr/bin/env bash
# Installs NM dispatcher: keeps LAN traffic local when VPN is active.
# Usage: sudo ./gsconnect-lan-bypass.deploy.sh

set -euo pipefail

SRC="$(dirname "$(realpath "${BASH_SOURCE[0]}")")/gsconnect-lan-bypass.dispatcher.sh"
DST="/etc/NetworkManager/dispatcher.d/90-gsconnect-lan-bypass"

sudo cp "$SRC" "$DST"
sudo chown root:root "$DST"
sudo chmod 755 "$DST"
echo "Installed: $DST"

echo "LAN subnets:"
ip route show scope link 2>/dev/null | awk '{
    iface=""
    for(i=1;i<=NF;i++) if($i=="dev"){iface=$(i+1);break}
    if(iface && $1 && iface!~/^(lo$|tun|tap|wg|ppp|ipsec|docker|virbr|veth|br-)/) printf "  %-18s %s\n",$1,iface
}'

echo "Applying rules (vpn-up):"
sudo "$DST" boot vpn-up

echo "Bypass rules:"
ip rule show | grep "priority 100" || echo "  (none — will activate on next VPN connect)"
echo "Monitor: sudo journalctl -t gsconnect-lan-bypass -f"
