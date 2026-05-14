#!/usr/bin/env bash
# /etc/NetworkManager/dispatcher.d/90-gsconnect-lan-bypass
#
# Policy routing: on VPN connect, force LAN subnet traffic through the main
# routing table (physical interface), keeping GSConnect (ports 1714-1764) alive.
#
# Deploy: sudo cp this /etc/NetworkManager/dispatcher.d/90-gsconnect-lan-bypass
#         sudo chmod 755 /etc/NetworkManager/dispatcher.d/90-gsconnect-lan-bypass

set -euo pipefail

ACTION="$2"

case "$ACTION" in
	vpn-up|vpn-down) ;;
	*) exit 0 ;;
esac

LOG_TAG="gsconnect-lan-bypass"
log() { printf '[%s] %s\n' "$LOG_TAG" "$*" | systemd-cat -t "$LOG_TAG" -p info 2>/dev/null || true; }

# Directly-connected LAN subnets, excluding virtual/tunnel interfaces.
discover_lan() {
	ip route show scope link 2>/dev/null | awk '{
		iface=""
		for(i=1;i<=NF;i++) if($i=="dev"){iface=$(i+1);break}
		if(iface && $1 && iface!~/^(lo$|tun|tap|wg|ppp|ipsec|docker|virbr|veth|br-)/) print $1,iface
	}'
}

add_rules() {
	local count=0
	while IFS=' ' read -r subnet iface; do
		if ip rule add to "$subnet" table main priority 100 2>/dev/null; then
			log "added rule: to $subnet table main (dev $iface)"
			count=$((count + 1))
		else
			log "rule already exists: to $subnet table main"
		fi
	done < <(discover_lan)
	log "vpn-up: added $count LAN bypass rule(s)"
}

remove_rules() {
	local count=0
	while IFS=' ' read -r subnet iface; do
		if ip rule del to "$subnet" table main priority 100 2>/dev/null; then
			log "removed rule: to $subnet table main"
			count=$((count + 1))
		fi
	done < <(discover_lan)
	log "vpn-down: removed $count LAN bypass rule(s)"
}

case "$ACTION" in
	vpn-up)   add_rules ;;
	vpn-down) remove_rules ;;
esac
