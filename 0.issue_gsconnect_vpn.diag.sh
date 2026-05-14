#!/usr/bin/env bash
# gsconnect-vpn-diag.sh — GSConnect + VPN connectivity diagnostic report
# Usage: ./0.issue_gsconnect_vpn.sh [phone-ip]
#
# Produces a layered relational report:
#   System → Interfaces → VPN Profiles → Routing → Firewall → GSConnect → Reachability → Diagnosis
#
# Parametrized by phone IP (optional); auto-discovers LAN subnet and VPN type.

set -uo pipefail

PHONE_IP="${1:-}"
HOSTNAME=$(hostname)
KERNEL=$(uname -r)
NOW=$(date '+%Y-%m-%d %H:%M %Z')
GS_PORTS="1714-1764"
GS_PORTS_TCP="1714:1764"
GS_PORTS_UDP="1714:1764"

# ── output helpers ─────────────────────────────────────────────────────────────
PAD=34
section() {
	printf '\n\033[1;36m[%s/%s]\033[0m %s\n' "$1" "$SECTIONS" "$2"
	printf '%.0s─' {1..68}
	printf '\n'
}
row()    { printf "  %-${PAD}s %s\n" "$1:" "${2:-(none)}"; }
ok()     { printf "  %-${PAD}s \033[32m%s\033[0m\n" "$1:" "${2:-ok}"; }
warn()   { printf "  %-${PAD}s \033[33m%s\033[0m\n" "$1:" "${2:-?}"; }
err()    { printf "  %-${PAD}s \033[31m%s\033[0m\n" "$1:" "${2:-✗}"; }
arrow()  { printf '    \033[90m→\033[0m %s\n' "$*"; }
indent() { sed 's/^/    /'; }
gcount() { grep -c "$1" <<<"${2:-}" 2>/dev/null || true; }

SECTIONS=7

# ── single-pass data collection ────────────────────────────────────────────────
# Interfaces
IP_LINK=$(ip -br link 2>/dev/null || true)
IP_ADDR=$(ip -br addr 2>/dev/null || true)
IP_ROUTE_MAIN=$(ip route 2>/dev/null || true)
IP_ROUTE_ALL=$(ip route show table all 2>/dev/null || true)

# VPN interfaces
VPN_IFACES=$(awk '$1 ~ /^(tun|tap|wg|ipsec|ppp)/ { print $1 }' <<<"$IP_LINK" 2>/dev/null || true)
LAN_DEFAULT_IFACE=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}' || true)

# Routing
DEFAULT_ROUTES=$(grep "^default" <<<"$IP_ROUTE_MAIN" || true)
ROUTES_VIA_VPN=$(awk -v vpn="${VPN_IFACES//$'\n'/|}" '
	BEGIN { split(vpn, a, "|"); for(i in a) pat[a[i]]=1 }
	{
		for(i=1;i<=NF;i++) {
			if($i=="dev" && pat[$(i+1)]) { print; next }
		}
	}' <<<"$IP_ROUTE_ALL" 2>/dev/null || true)

LAN_SUBNETS=$(ip route 2>/dev/null |
	awk '/scope link/ && /src/ {
		for(i=1;i<=NF;i++) {
			if($i=="scope") break
			if($i!="proto" && $i!="kernel" && prev!="proto" && prev!="kernel")
				subnet=$i
			prev=$i
		}
		if(subnet && !seen[subnet]++) print subnet
	}' || true)

# Firewall
NFT_OUT=$(sudo nft list ruleset 2>/dev/null || true)
NFT_AVAILABLE=$([[ -n "$NFT_OUT" ]] && echo "yes" || echo "no")

IPT_OUT=$(sudo iptables -L -n -v 2>/dev/null || true)
IPT_AVAILABLE=$([[ -n "$IPT_OUT" ]] && echo "yes" || echo "no")

FW_GS_DROPS=""
if [[ "$NFT_AVAILABLE" == "yes" ]]; then
	FW_GS_DROPS=$(grep -iE "171[4-9]|17[2-5][0-9]|176[0-4]" <<<"$NFT_OUT" | grep -iE "drop|reject" || true)
fi
if [[ -z "$FW_GS_DROPS" ]] && [[ "$IPT_AVAILABLE" == "yes" ]]; then
	FW_GS_DROPS=$(grep -iE "dpt:171[4-9]|dpt:17[2-5][0-9]|dpt:176[0-4]" <<<"$IPT_OUT" |
		grep -iE "DROP|REJECT" || true)
fi

# GSConnect process
GS_PROCESS=$(ps aux 2>/dev/null | grep -i "gsconnect\|kdeconnect" | grep -v grep || true)
GS_PROCESS_COUNT=$(grep -c . <<<"${GS_PROCESS:-}" 2>/dev/null || echo 0)

# GSConnect listeners
GS_LISTEN_TCP=$(ss -tlnp 2>/dev/null | grep -E "171[4-9]|17[2-5][0-9]|176[0-4]" || true)
GS_LISTEN_UDP=$(ss -ulnp 2>/dev/null | grep -E "171[4-9]|17[2-5][0-9]|176[0-4]" || true)
GS_LISTEN_COUNT=$(($(grep -c . <<<"${GS_LISTEN_TCP:-}" 2>/dev/null || echo 0) +
	$(grep -c . <<<"${GS_LISTEN_UDP:-}" 2>/dev/null || echo 0)))

# mDNS / Avahi
AVAHI_RUNNING=$(systemctl is-active avahi-daemon 2>/dev/null || echo "inactive")
AVAHI_BROWSE=$(avahi-browse -atp 2>/dev/null | grep -i "kdeconnect\|gsconnect" | head -5 || true)

# NetworkManager VPN connections
NM_VPN_ACTIVE=$(nmcli -t -f NAME,TYPE,DEVICE connection show --active 2>/dev/null |
	grep -iE "vpn|tun|wg|ipsec|wireguard|openvpn" || true)
NM_VPN_ALL=$(nmcli -t -f NAME,TYPE connection show 2>/dev/null |
	grep -iE "vpn|tun|wg|ipsec|wireguard|openvpn" || true)

# Check never-default (split-tunnel) for active VPNs
NM_NEVER_DEFAULT_CHECK=""
while IFS=: read -r name _type dev; do
	[[ -z "$name" ]] && continue
	never=$(nmcli -t -f ipv4.never-default connection show "$name" 2>/dev/null |
		awk -F: '{print $2}' || true)
	NM_NEVER_DEFAULT_CHECK+="$name → ipv4.never-default=${never:-?}"$'\n'
done <<<"$NM_VPN_ACTIVE"

# Firewall zone info
FIREWALLD_ACTIVE=$(systemctl is-active firewalld 2>/dev/null || echo "inactive")
if [[ "$FIREWALLD_ACTIVE" == "active" ]]; then
	FW_DEFAULT_ZONE=$(sudo firewall-cmd --get-default-zone 2>/dev/null || echo "?")
	FW_ACTIVE_ZONES=$(sudo firewall-cmd --get-active-zones 2>/dev/null || true)
	FW_VPN_ZONE=""
	while IFS= read -r line; do
		[[ "$line" =~ ^[[:space:]] ]] && continue
		z="${line%% *}"
		[[ -n "$z" ]] && FW_VPN_ZONE+="$z (active)"$'\n'
	done <<<"$FW_ACTIVE_ZONES"
	FW_GS_SERVICES=$(sudo firewall-cmd --list-services 2>/dev/null | grep -i "kdeconnect\|gsconnect" || true)
	FW_GS_PORTS=$(sudo firewall-cmd --list-ports 2>/dev/null | grep -E "171[4-9]|17[2-5][0-9]|176[0-4]" || true)
else
	FW_DEFAULT_ZONE=""
	FW_ACTIVE_ZONES=""
	FW_VPN_ZONE=""
	FW_GS_SERVICES=""
	FW_GS_PORTS=""
fi

# Gateway
LAN_GW=$(ip route 2>/dev/null | awk '/default/ && !/tun|tap|wg|ppp|ipsec/ {print $3; exit}' || true)

# Connectivity tests
PING_LAN_GW=""
[[ -n "$LAN_GW" ]] && PING_LAN_GW=$(ping -c 2 -W 2 "$LAN_GW" 2>/dev/null | tail -1 || true)

PING_PHONE=""
[[ -n "${PHONE_IP:-}" ]] && PING_PHONE=$(ping -c 2 -W 2 "$PHONE_IP" 2>/dev/null | tail -1 || true)

# DNS resolution check
DNS_LOCAL=$(resolvectl 2>/dev/null | grep "DNS Servers" | head -1 || \
	awk '/nameserver/ {print $2}' /etc/resolv.conf 2>/dev/null | tr '\n' ' ' || true)

# ══════════════════════════════════════════════════════════════════════════════
printf '\033[1m GSConnect / KDE Connect — VPN Block Diagnostic\033[0m\n'
printf ' Host    : %s\n' "$HOSTNAME"
printf ' Kernel  : %s\n' "$KERNEL"
printf ' Time    : %s\n' "$NOW"
[[ -n "${PHONE_IP:-}" ]] && printf ' Phone IP: %s\n' "$PHONE_IP"

# ── 1. Network Interfaces ─────────────────────────────────────────────────────
section 1 "Network Interfaces"

printf '\n  Physical / LAN interfaces:\n'
awk '!/lo|tun|tap|wg|ppp|ipsec|veth|docker|br-|virbr/ && NF>=2 {
	printf "    %-10s %s\n", $1, substr($0, index($0,$2))
}' <<<"$IP_LINK" | indent

printf '\n  VPN interfaces:\n'
if [[ -n "$VPN_IFACES" ]]; then
	awk -v vpn="${VPN_IFACES//$'\n'/ }" '
		BEGIN { split(vpn, a); for(i in a) pat[a[i]]=1 }
		pat[$1] { printf "    %-10s %s\n", $1, substr($0, index($0,$2)) }
	' <<<"$IP_LINK" | indent
else
	printf '    (none detected)\n'
fi

printf '\n  LAN subnets (scope link):\n'
if [[ -n "$LAN_SUBNETS" ]]; then
	printf '%s\n' "$LAN_SUBNETS" | indent
else
	printf '    (none)\n'
fi

if [[ -z "$VPN_IFACES" ]]; then
	warn "VPN interfaces" "none — is a VPN actually connected?"
else
	ok "VPN interfaces" \
		"$(wc -l <<<"$VPN_IFACES" | tr -d ' ') found ($(tr '\n' ' ' <<<"$VPN_IFACES"))"
fi

# ── 2. VPN Configuration ──────────────────────────────────────────────────────
section 2 "VPN Configuration (NetworkManager)"

printf '\n  Active VPN connections:\n'
if [[ -n "$NM_VPN_ACTIVE" ]]; then
	printf '%s\n' "$NM_VPN_ACTIVE" | awk -F: '{printf "    %-20s type: %-15s dev: %s\n", $1, $2, $3}' | indent
else
printf '    (no active VPN connections found)\n'
fi

printf '\n  All VPN profiles:\n'
if [[ -n "$NM_VPN_ALL" ]]; then
	printf '%s\n' "$NM_VPN_ALL" | awk -F: '{printf "    %-20s type: %s\n", $1, $2}' | indent
else
	printf '    (no VPN profiles)\n'
fi

printf '\n  Split-tunnel check (ipv4.never-default):\n'
if [[ -n "$NM_NEVER_DEFAULT_CHECK" ]]; then
	printf '%s\n' "$NM_NEVER_DEFAULT_CHECK" | indent
else
	printf '    (no active VPN to check)\n'
fi

if [[ -n "$NM_VPN_ACTIVE" ]]; then
	while IFS=: read -r name _type _dev; do
		[[ -z "$name" ]] && continue
		never=$(awk -F: -v n="$name" '$1 ~ n {print $2}' <<<"$NM_NEVER_DEFAULT_CHECK" | tr -d ' ')
		if [[ "$never" == "yes" ]]; then
			ok "Split-tunnel: $name" "never-default=true — VPN is NOT default gateway"
		else
			err "Split-tunnel: $name" \
				"never-default=${never:-?} — VPN IS default gateway; LAN traffic goes into tunnel"
		fi
	done <<<"$NM_VPN_ACTIVE"
fi

# ── 3. Routing ─────────────────────────────────────────────────────────────────
section 3 "Routing Table"

printf '\n  Default routes:\n'
if [[ -n "$DEFAULT_ROUTES" ]]; then
	printf '%s\n' "$DEFAULT_ROUTES" | indent
else
	printf '    (none)\n'
fi

printf '\n  Routes via VPN interfaces:\n'
if [[ -n "$ROUTES_VIA_VPN" ]]; then
	printf '%s\n' "$ROUTES_VIA_VPN" | indent
else
	printf '    (none)\n'
fi

# Check if default goes through VPN
DEFAULT_VIA_VPN=$(awk '/^default/ && /dev (tun|tap|wg|ppp|ipsec)/ {print}' <<<"$DEFAULT_ROUTES" || true)
if [[ -n "$DEFAULT_VIA_VPN" ]]; then
	err "Default route via VPN" \
		"all traffic (incl. LAN) routed through VPN tunnel"
else
	ok "Default route via VPN" "no — LAN traffic stays local"
fi

# Check LAN subnet routes
if [[ -n "$LAN_SUBNETS" ]] && [[ -n "$VPN_IFACES" ]]; then
	while IFS= read -r subnet; do
		[[ -z "$subnet" ]] && continue
		has_route=$(grep -c "$subnet" <<<"$IP_ROUTE_MAIN" 2>/dev/null || true)
		if [[ "$has_route" -eq 0 ]]; then
			warn "LAN subnet route" "$subnet — no explicit route; may use VPN default"
		else
			ok "LAN subnet route" "$subnet — explicit route present"
		fi
	done <<<"$LAN_SUBNETS"
fi

# ── 4. Firewall ────────────────────────────────────────────────────────────────
section 4 "Firewall Rules"

printf '\n  nftables (nft) available: %s\n' "$NFT_AVAILABLE"
printf '  iptables  available: %s\n' "$IPT_AVAILABLE"

printf '\n  Rules blocking GSConnect ports (%s):\n' "$GS_PORTS"
if [[ -n "$FW_GS_DROPS" ]]; then
	printf '%s\n' "$FW_GS_DROPS" | indent
	err "GSConnect port blocks" "firewall has DROP/REJECT for GSConnect ports"
else
	printf '    (none found)\n'
	ok "GSConnect port blocks" "no explicit blocks detected"
fi

# firewalld
printf '\n  firewalld: %s\n' "$FIREWALLD_ACTIVE"
if [[ "$FIREWALLD_ACTIVE" == "active" ]]; then
	row "Default zone" "$FW_DEFAULT_ZONE"
	printf '  Active zones:\n'
	printf '%s\n' "$FW_ACTIVE_ZONES" | indent
	if [[ -n "$FW_GS_SERVICES" ]]; then
		ok "kdeconnect service" "present in zone"
	else
		warn "kdeconnect service" "not in active zone rules"
	fi
	if [[ -n "$FW_GS_PORTS" ]]; then
		ok "GSConnect ports allowed" "ports explicitly opened"
	else
		warn "GSConnect ports allowed" "ports not explicitly opened in firewalld"
	fi
fi

# ── 5. GSConnect Process & Listeners ────────────────────────────────────────────
section 5 "GSConnect / KDE Connect"

printf '\n  Process:\n'
if [[ "$GS_PROCESS_COUNT" -gt 0 ]]; then
	printf '%s\n' "$GS_PROCESS" | indent
	ok "Running" "yes (${GS_PROCESS_COUNT} process(es))"
else
	err "Running" "no — GSConnect/KDE Connect not running"
fi

printf '\n  TCP listeners (ports %s):\n' "$GS_PORTS"
if [[ -n "$GS_LISTEN_TCP" ]]; then
	printf '%s\n' "$GS_LISTEN_TCP" | indent
	ok "TCP listener" "listening"
else
	err "TCP listener" "no listener on ports ${GS_PORTS}"
fi

printf '\n  UDP listeners (ports %s):\n' "$GS_PORTS"
if [[ -n "$GS_LISTEN_UDP" ]]; then
	printf '%s\n' "$GS_LISTEN_UDP" | indent
	ok "UDP listener" "listening"
else
	err "UDP listener" "no listener on ports ${GS_PORTS}"
fi

# mDNS
printf '\n  Avahi / mDNS:\n'
row "avahi-daemon" "$AVAHI_RUNNING"
if [[ -n "$AVAHI_BROWSE" ]]; then
	printf '%s\n' "$AVAHI_BROWSE" | indent
	ok "Device discoverable" "KDE Connect service advertised via mDNS"
else
	warn "Device discoverable" "no KDE Connect mDNS entries found"
fi

printf '\n  DNS servers (should be local for LAN resolution):\n'
row "DNS" "${DNS_LOCAL:-(unknown)}"

# ── 6. Reachability ────────────────────────────────────────────────────────────
section 6 "Reachability Tests"

row "LAN gateway" "${LAN_GW:-(unknown)}"
if [[ -n "$PING_LAN_GW" ]]; then
	ok "ping LAN gateway" "${PING_LAN_GW}"
else
	err "ping LAN gateway" "unreachable"
fi

if [[ -n "${PHONE_IP:-}" ]]; then
	if [[ -n "$PING_PHONE" ]]; then
		ok "ping phone ($PHONE_IP)" "${PING_PHONE}"
	else
		err "ping phone ($PHONE_IP)" "unreachable — VPN may be intercepting LAN traffic"
	fi
else
	row "ping phone" \
		"(no IP provided — run: $0 <phone-ip>)"
fi

# ── 7. Supplementary Info ──────────────────────────────────────────────────────
section 7 "Supplementary Info"

printf '\n  Socket summary (GSConnect ports):\n'
ss -tlnpu 2>/dev/null | grep -E "171[4-9]|17[2-5][0-9]|176[0-4]" | indent || printf '    (none)\n'

printf '\n  Full routing table (main):\n'
printf '%s\n' "$IP_ROUTE_MAIN" | indent

# Check for common VPN kill-switch patterns
NM_DISPATCHER_SCRIPTS=$(ls /etc/NetworkManager/dispatcher.d/ 2>/dev/null | grep -iE "vpn|kill.switch|firewall" || true)
if [[ -n "$NM_DISPATCHER_SCRIPTS" ]]; then
	printf '\n  NetworkManager dispatcher scripts (VPN-related):\n'
	printf '%s\n' "$NM_DISPATCHER_SCRIPTS" | indent
fi

# ══════════════════════════════════════════════════════════════════════════════
printf '\n\033[1;33m[★ Diagnosis]\033[0m\n'
printf '%.0s─' {1..68}
printf '\n'

ISSUES=0

# 1. VPN default gateway
if [[ -n "$DEFAULT_VIA_VPN" ]]; then
	err "CRITICAL [Routing]" \
		"Default route via VPN — all LAN traffic (including GSConnect) pushed into tunnel"
	ISSUES=$((ISSUES + 1))
fi

# 2. Split-tunnel config
if [[ -n "$NM_NEVER_DEFAULT_CHECK" ]]; then
	while IFS= read -r line; do
		grep -q "never-default=no\|never-default=?\|never-default=$" <<<"$line" 2>/dev/null || \
			grep -qv "never-default=yes" <<<"$line" 2>/dev/null
		if [[ $? -eq 0 ]] || ! grep -q "never-default=yes" <<<"$line" 2>/dev/null; then
			:
		fi
	done <<<"$NM_NEVER_DEFAULT_CHECK"
fi

if [[ -n "$NM_VPN_ACTIVE" ]]; then
	while IFS=: read -r name _type _dev; do
		[[ -z "$name" ]] && continue
		never=$(awk -F: -v n="$name" '$1 ~ n {print $2}' <<<"$NM_NEVER_DEFAULT_CHECK" | tr -d ' ')
		if [[ "$never" != "yes" ]]; then
			warn "CONFIG [VPN: $name]" \
				"ipv4.never-default=${never:-?} — VPN is default gateway; set never-default=yes for split-tunnel"
			ISSUES=$((ISSUES + 1))
		fi
	done <<<"$NM_VPN_ACTIVE"
fi

# 3. GSConnect not running
if [[ "$GS_PROCESS_COUNT" -eq 0 ]]; then
	err "CRITICAL [GSConnect]" "Process not running — start GSConnect/KDE Connect"
	ISSUES=$((ISSUES + 1))
fi

# 4. No listener
if [[ "$GS_LISTEN_COUNT" -eq 0 ]]; then
	err "CRITICAL [Ports]" \
		"No listener on ${GS_PORTS}/tcp or udp — GSConnect cannot receive connections"
	ISSUES=$((ISSUES + 1))
fi

# 5. Firewall blocks
if [[ -n "$FW_GS_DROPS" ]]; then
	err "CRITICAL [Firewall]" \
		"GSConnect ports blocked by firewall DROP/REJECT rules"
	ISSUES=$((ISSUES + 1))
fi

# 6. firewalld missing service
if [[ "$FIREWALLD_ACTIVE" == "active" ]] && [[ -z "$FW_GS_SERVICES" ]] && [[ -z "$FW_GS_PORTS" ]]; then
	warn "CONFIG [firewalld]" \
		"GSConnect ports not opened in firewalld; blocked by default zone policy"
	ISSUES=$((ISSUES + 1))
fi

# 7. LAN gateway unreachable
if [[ -n "$LAN_GW" ]] && [[ -z "$PING_LAN_GW" ]]; then
	warn "CONNECTIVITY [Gateway]" \
		"LAN gateway unreachable — VPN may be intercepting all traffic"
	ISSUES=$((ISSUES + 1))
fi

# 8. Phone unreachable
if [[ -n "${PHONE_IP:-}" ]] && [[ -z "$PING_PHONE" ]]; then
	warn "CONNECTIVITY [Phone]" \
		"Phone ($PHONE_IP) unreachable — confirm phone is on same LAN and awake"
	ISSUES=$((ISSUES + 1))
fi

# 9. Avahi
if [[ "$AVAHI_RUNNING" != "active" ]]; then
	warn "CONFIG [mDNS]" \
		"avahi-daemon not running — device discovery via mDNS won't work"
	ISSUES=$((ISSUES + 1))
fi

printf '\n  %d issue(s) detected.\n' "$ISSUES"

printf '\n  Causal chain (evidence-based):\n'
if [[ -n "$DEFAULT_VIA_VPN" ]]; then
	arrow "Root: VPN has default route → all traffic goes through tunnel interface"
	if [[ -n "$NM_VPN_ACTIVE" ]]; then
		arrow "  Active VPN: $(echo "$NM_VPN_ACTIVE" | cut -d: -f1 | head -1)"
	fi
	arrow "  GSConnect sends/receives on LAN IP → packets redirected into VPN → lost/dropped"
fi
if [[ -z "$DEFAULT_VIA_VPN" ]] && [[ -n "$FW_GS_DROPS" ]]; then
	arrow "Root: Firewall explicitly blocks GSConnect ports (${GS_PORTS})"
	arrow "  → GSConnect traffic dropped before reaching application"
fi
if [[ -z "$DEFAULT_VIA_VPN" ]] && [[ -z "$FW_GS_DROPS" ]] && [[ "$FIREWALLD_ACTIVE" == "active" ]]; then
	arrow "Root: firewalld default zone may be blocking GSConnect — no allow rule for ports ${GS_PORTS}"
fi
if [[ "$GS_LISTEN_COUNT" -eq 0 ]] && [[ "$GS_PROCESS_COUNT" -gt 0 ]]; then
	arrow "GSConnect running but not listening — may be bound to wrong interface or not fully initialized"
fi

printf '\n  Recommended actions:\n'
IDX=1
if [[ -n "$DEFAULT_VIA_VPN" ]]; then
	printf '    %d.  Enable split-tunneling (preferred fix):\n' "$IDX"; IDX=$((IDX+1))
	printf '        nmcli connection modify "<VPN-NAME>" ipv4.never-default yes\n'
	printf '        nmcli connection up "<VPN-NAME>"\n'
	printf '    %d.  OR add explicit LAN route:\n' "$IDX"; IDX=$((IDX+1))
	[[ -n "$LAN_SUBNETS" ]] && \
		printf '        sudo ip route add %s via %s dev %s\n' \
			"$(head -1 <<<"$LAN_SUBNETS")" "${LAN_GW:-<gw>}" "${LAN_DEFAULT_IFACE:-<lan-iface>}"
fi
if [[ -n "$FW_GS_DROPS" ]] || [[ "$FIREWALLD_ACTIVE" == "active" ]]; then
	printf '    %d.  Open GSConnect ports in firewall:\n' "$IDX"; IDX=$((IDX+1))
	printf '        # firewalld:\n'
	printf '        sudo firewall-cmd --permanent --add-port=%s/tcp\n' "$GS_PORTS_TCP"
	printf '        sudo firewall-cmd --permanent --add-port=%s/udp\n' "$GS_PORTS_UDP"
	printf '        sudo firewall-cmd --reload\n'
	printf '        # OR ufw:\n'
	printf '        sudo ufw allow %s/tcp\n' "$GS_PORTS_TCP"
	printf '        sudo ufw allow %s/udp\n' "$GS_PORTS_UDP"
fi
if [[ "$GS_PROCESS_COUNT" -eq 0 ]]; then
	printf '    %d.  Start GSConnect / KDE Connect:\n' "$IDX"; IDX=$((IDX+1))
	printf '        # Launch via GNOME Shell extension or:\n'
	printf '        systemctl --user restart kdeconnect 2>/dev/null || \\\n'
	printf '            flatpak run org.gnome.Shell.Extensions 2>/dev/null\n'
fi
if [[ "$AVAHI_RUNNING" != "active" ]]; then
	printf '    %d.  Start mDNS for device discovery:\n' "$IDX"; IDX=$((IDX+1))
	printf '        sudo systemctl enable --now avahi-daemon\n'
fi
printf '\n'
