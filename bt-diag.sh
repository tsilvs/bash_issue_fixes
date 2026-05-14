#!/usr/bin/env bash
# bt-diag.sh — Structured Bluetooth device diagnostic report
# Usage: ./bt-diag.sh [device-name]
#
# Produces a layered relational report:
#   Adapter → Device Pairing → HID Binding → Config → Services → Logs → Diagnosis
#
# Parametrized by device display name; discovers MAC automatically from bluetoothctl.

set -uo pipefail

DEVICE_NAME="${1:-Wireless Controller}"
KERNEL=$(uname -r)
NOW=$(date '+%Y-%m-%d %H:%M %Z')

# ── output helpers ─────────────────────────────────────────────────────────────
PAD=32
section() {
	printf '\n\033[1;36m[%s/%s]\033[0m %s\n' "$1" "$SECTIONS" "$2"
	printf '%.0s─' {1..64}
	printf '\n'
}
row() { printf "  %-${PAD}s %s\n" "$1:" "${2:-(none)}"; }
ok() { printf "  %-${PAD}s \033[32m%s\033[0m\n" "$1:" "${2:-ok}"; }
warn() { printf "  %-${PAD}s \033[33m%s\033[0m\n" "$1:" "${2:-?}"; }
err() { printf "  %-${PAD}s \033[31m%s\033[0m\n" "$1:" "${2:-✗}"; }
arrow() { printf '    \033[90m→\033[0m %s\n' "$*"; }
indent() { sed 's/^/    /'; }
# grep -c returns exit 1 on zero matches; || 0 keeps it numeric
gcount() { grep -c "$1" <<<"${2:-}" 2>/dev/null || true; }

SECTIONS=6

# ── resolve MAC from device name ───────────────────────────────────────────────
DEVICE_MAC=$(bluetoothctl devices 2>/dev/null |
	awk -v n="$DEVICE_NAME" 'index($0, n) { print $2; exit }')

[[ -z "$DEVICE_MAC" ]] && {
	printf 'Error: device "%s" not found.\nPaired devices:\n' "$DEVICE_NAME" >&2
	bluetoothctl devices 2>/dev/null >&2
	exit 1
}

# ── single-pass data collection ────────────────────────────────────────────────
BT_SHOW=$(bluetoothctl show 2>/dev/null)
BT_INFO=$(bluetoothctl info "$DEVICE_MAC" 2>/dev/null)
LSMOD_OUT=$(lsmod 2>/dev/null)
JOURNAL_BT=$(journalctl -u bluetooth -b --no-pager -n 500 2>/dev/null)
# Adapter properties via D-Bus (more reliable than btmgmt for Connectable)
DBUS_ADAPTER=$(dbus-send --system --print-reply --dest=org.bluez /org/bluez/hci0 \
	org.freedesktop.DBus.Properties.GetAll string:org.bluez.Adapter1 2>/dev/null || true)

# adapter fields
ADAPTER_MAC=$(awk '/^Controller/{print $2; exit}' <<<"$BT_SHOW")
ADAPTER_MFR=$(awk '/^\s*Manufacturer:/{print $2}' <<<"$BT_SHOW")
ADAPTER_VER=$(awk '/^\s*Version:/{print $2}' <<<"$BT_SHOW")
ADAPTER_POWERED=$(awk '/^\s*Powered:/{print $2; exit}' <<<"$BT_SHOW")
ADAPTER_CONNECTABLE=$(grep -A2 '"Connectable"' <<<"$DBUS_ADAPTER" |
	awk '/boolean/{print $NF}')

# device fields
MODALIAS=$(awk '/^\s*Modalias:/{print $2}' <<<"$BT_INFO")
VID=$(grep -oP '(?<=v)[0-9A-Fa-f]{4}' <<<"$MODALIAS" | head -1 || true)
PID=$(grep -oP '(?<=p)[0-9A-Fa-f]{4}' <<<"$MODALIAS" | head -1 || true)
PAIRED=$(awk '/^\s*Paired:/{print $2}' <<<"$BT_INFO")
BONDED=$(awk '/^\s*Bonded:/{print $2}' <<<"$BT_INFO")
TRUSTED=$(awk '/^\s*Trusted:/{print $2}' <<<"$BT_INFO")
CONNECTED=$(awk '/^\s*Connected:/{print $2}' <<<"$BT_INFO")
DEVICE_CLASS=$(awk '/^\s*Class:/{print $2}' <<<"$BT_INFO")
DEVICE_ICON=$(awk '/^\s*Icon:/{print $2}' <<<"$BT_INFO")

# config (effective = no comments, no blank lines)
MAIN_CONF_EFF=$(grep -v '^[[:space:]]*[#;]\|^[[:space:]]*$' \
	/etc/bluetooth/main.conf 2>/dev/null || true)
INPUT_CONF_EFF=$(grep -v '^[[:space:]]*[#;]\|^[[:space:]]*$' \
	/etc/bluetooth/input.conf 2>/dev/null || true)
CONTROLLER_MODE=$(awk -F'=' '/ControllerMode/{gsub(/[[:space:]]/, "", $2); print $2}' \
	<<<"$MAIN_CONF_EFF")
FAST_CONNECTABLE=$(awk -F'=' '/FastConnectable/{gsub(/[[:space:]]/, "", $2); print $2}' \
	<<<"$MAIN_CONF_EFF")
CLASSIC_BONDED=$(awk -F'=' '/ClassicBondedOnly/{gsub(/[[:space:]]/, "", $2); print $2}' \
	<<<"$INPUT_CONF_EFF")
[[ -z "$CLASSIC_BONDED" ]] && CLASSIC_BONDED="true (default)"

# HID binding
HID_PS_LOADED=$(gcount '^hid_playstation' "$LSMOD_OUT")
HID_SONY_LOADED=$(gcount '^hid_sony' "$LSMOD_OUT")
HID_BUS_TOTAL=$(ls /sys/bus/hid/devices/ 2>/dev/null | wc -l)
HID_TARGET_BUS=""
if [[ -n "${VID:-}" ]]; then
	while IFS= read -r d; do
		modal=$(cat "/sys/bus/hid/devices/$d/modalias" 2>/dev/null || true)
		drv=$(readlink -f "/sys/bus/hid/devices/$d/driver" 2>/dev/null |
			xargs basename 2>/dev/null || true)
		[[ "${modal^^}" =~ V${VID^^} ]] &&
			HID_TARGET_BUS+="${d} [driver: ${drv:-unbound}]"$'\n'
	done < <(ls /sys/bus/hid/devices/ 2>/dev/null)
	# UHID fallback — UserspaceHID=true routes through /dev/uhid; check via hidraw
	if [[ -z "$HID_TARGET_BUS" ]]; then
		for hr_path in /sys/class/hidraw/hidraw*/device; do
			[[ -e "$hr_path" ]] || continue
			modal=$(cat "${hr_path}/modalias" 2>/dev/null || true)
			[[ "${modal^^}" =~ V${VID^^} ]] || continue
			hr_name=$(basename "$(dirname "$hr_path")")
			drv=$(basename "$(readlink -f "${hr_path}/driver" 2>/dev/null)" 2>/dev/null || echo "unbound")
			HID_TARGET_BUS+="${hr_name} [uhid, driver: ${drv}]"$'\n'
		done
	fi
fi
BT_INPUT_PATHS=$(ls /dev/input/by-path/ 2>/dev/null | grep -i blue || true)
# UHID devices (UserspaceHID=true) don't appear with "bluetooth" in by-path — check via hidraw
if [[ -z "$BT_INPUT_PATHS" ]] && [[ -n "${VID:-}" ]]; then
	for hr_path in /sys/class/hidraw/hidraw*/device; do
		[[ -e "$hr_path" ]] || continue
		modal=$(cat "${hr_path}/modalias" 2>/dev/null || true)
		[[ "${modal^^}" =~ V${VID^^} ]] || continue
		inputs=$(ls "${hr_path}/input/" 2>/dev/null | tr '\n' ' ' || true)
		[[ -n "${inputs// /}" ]] && BT_INPUT_PATHS+="${inputs% } (uhid)"
	done
fi

# services that may claim HID input
CONFLICT_SVCS=$(systemctl list-units --state=running --no-pager 2>/dev/null |
	grep -iE "inputplumber|input.remapper|steam|controller|gamepad" |
	awk '{print $1}' | tr '\n' ' ' || true)

# log analysis
MGMT_FAIL_COUNT=$(gcount "Failed to set mode" "$JOURNAL_BT")
MGMT_FAIL_LINES=$(grep "Failed to set mode" <<<"$JOURNAL_BT" | tail -3 || true)
MAC_EVENTS=$(grep -i "${DEVICE_MAC//:/_}\|${DEVICE_MAC}" <<<"$JOURNAL_BT" |
	tail -8 || true)
PSCAN_SERVICE_STATE=$(systemctl is-active bluetooth-pscan.service 2>/dev/null || true)
HCI_PSCAN_STATE=$(hciconfig hci0 2>/dev/null | grep -oE 'PSCAN|ISCAN' | tr '\n' ' ' || true)

# MAC locally-administered bit (bit1 of first octet → non-factory address)
MAC_FIRST=$(printf '%d' "0x${DEVICE_MAC%%:*}" 2>/dev/null || echo 0)

# ══════════════════════════════════════════════════════════════════════════════
printf '\033[1m Bluetooth Device Diagnostic\033[0m\n'
printf ' Device : %s  (%s)\n' "$DEVICE_NAME" "$DEVICE_MAC"
printf ' Time   : %s  |  Kernel: %s\n' "$NOW" "$KERNEL"

# ── 1. Adapter ────────────────────────────────────────────────────────────────
section 1 "Adapter  [${ADAPTER_MAC:-unknown}]"

row "Manufacturer / Version" "${ADAPTER_MFR:-?} / ${ADAPTER_VER:-?}"
[[ "$ADAPTER_POWERED" == "yes" ]] &&
	ok "Powered" "yes" ||
	err "Powered" "no — adapter off"

if [[ "$ADAPTER_CONNECTABLE" == "true" ]]; then
	ok "Connectable (page scan)" "true"
else
	err "Connectable (page scan)" \
		"FALSE — incoming page scans ignored; ${DEVICE_NAME} cannot reconnect"
fi

[[ -n "$CONTROLLER_MODE" ]] &&
	warn "ControllerMode (main.conf)" \
		"${CONTROLLER_MODE}  ← triggers MGMT_OP_SET_BREDR/LE at boot" ||
	ok "ControllerMode (main.conf)" \
		"not set (hardware default — avoids explicit mode-set commands)"

[[ "$FAST_CONNECTABLE" == "true" ]] &&
	ok "FastConnectable" "true" ||
	warn "FastConnectable" "false  ← slower page response"

if [[ "$MGMT_FAIL_COUNT" -gt 0 ]]; then
	err "MGMT mode-set failures" "${MGMT_FAIL_COUNT}× this boot"
	printf '%s\n' "$MGMT_FAIL_LINES" | indent
else
	ok "MGMT mode-set failures" "none"
fi

# ── 2. Device Pairing State ───────────────────────────────────────────────────
section 2 "Device Pairing State  [${DEVICE_MAC}]"

row "Modalias" "$MODALIAS"
row "VID:PID" "${VID:-?}:${PID:-?}"
row "Class / Icon" "${DEVICE_CLASS:-?} / ${DEVICE_ICON:-?}"

for fv in "Paired:$PAIRED" "Bonded:$BONDED" "Trusted:$TRUSTED" "Connected:$CONNECTED"; do
	f="${fv%%:*}"
	v="${fv#*:}"
	[[ "$v" == "yes" ]] && ok "$f" "$v" || err "$f" "$v"
done

if (((MAC_FIRST & 2) != 0)); then
	warn "MAC address type" \
		"Locally administered (0x${DEVICE_MAC%%:*}) — non-factory OUI; atypical for BR/EDR"
else
	ok "MAC address type" "Globally administered (factory OUI)"
fi

printf '  Profiles (UUIDs):\n'
awk '/^\s*UUID:/{$1=""; print "    "$0}' <<<"$BT_INFO"

# ── 3. HID Binding ────────────────────────────────────────────────────────────
section 3 "HID Binding  [VID=${VID:-?} PID=${PID:-?}]"

[[ "${VID^^}" == "054C" ]] &&
	row "Expected driver" "hid-playstation (primary)  hid-sony (fallback)" ||
	row "Expected driver" "unknown (non-Sony VID: ${VID:-?})"

[[ "$HID_PS_LOADED" -gt 0 ]] &&
	ok "hid-playstation loaded" "yes" ||
	err "hid-playstation loaded" "no  — run: modprobe hid-playstation"
[[ "$HID_SONY_LOADED" -gt 0 ]] &&
	ok "hid-sony loaded" "yes" ||
	warn "hid-sony loaded" "no"

for mod in hid-playstation hid-sony; do
	mod_key="${mod//-/_}"
	mod_file=$(find "/lib/modules/$KERNEL" \
		\( -name "${mod_key}.ko*" -o -name "${mod}.ko*" \) 2>/dev/null | head -1 || true)
	[[ -n "$mod_file" ]] &&
		ok "On-disk: ${mod}" "${mod_file##*/lib/modules/$KERNEL/}" ||
		err "On-disk: ${mod}" "not found in kernel tree"
done

row "HID bus devices (total)" "$HID_BUS_TOTAL"
if [[ -n "$HID_TARGET_BUS" ]]; then
	ok "Target VID in HID bus" "yes"
	printf '%s' "$HID_TARGET_BUS" | indent
else
	err "Target VID in HID bus" \
		"absent — HID profile not established (L2CAP channels not open)"
fi

if [[ -n "$BT_INPUT_PATHS" ]]; then
	ok "/dev/input/by-path BT entries" "yes"
	printf '%s\n' "$BT_INPUT_PATHS" | indent
else
	err "/dev/input/by-path BT entries" \
		"none — no BT input device created"
fi

# ── 4. Configuration ──────────────────────────────────────────────────────────
section 4 "Configuration"

printf '  /etc/bluetooth/main.conf (effective):\n'
printf '%s\n' "$MAIN_CONF_EFF" | indent

printf '\n  /etc/bluetooth/input.conf (effective):\n'
printf '%s\n' "$INPUT_CONF_EFF" | indent

printf '\n'
[[ "$CLASSIC_BONDED" == "false" ]] &&
	ok "ClassicBondedOnly (effective)" \
		"false — HID connections not bond-gated" ||
	warn "ClassicBondedOnly (effective)" \
		"${CLASSIC_BONDED}  — HID accept requires valid bond on file"

# ── 5. Input Services ─────────────────────────────────────────────────────────
section 5 "Input Services (potential HID conflict)"

if [[ -n "${CONFLICT_SVCS// /}" ]]; then
	for svc in $CONFLICT_SVCS; do warn "Running" "$svc"; done
else
	ok "Conflicting services" "none detected"
fi

# ── 6. Log Events ─────────────────────────────────────────────────────────────
section 6 "Log Events (this boot)"

printf '  bluetooth.service (last 10, endpoint lines omitted):\n'
grep -v "Endpoint" <<<"$JOURNAL_BT" | tail -10 | indent

printf '\n  Device-specific events (MAC %s):\n' "$DEVICE_MAC"
[[ -n "$MAC_EVENTS" ]] &&
	printf '%s\n' "$MAC_EVENTS" | indent ||
	printf '    (none)\n'

printf '\n  dmesg (bt / hid relevant):\n'
dmesg -T 2>/dev/null |
	grep -i "bluetooth\|hid.*blue\|blue.*hid\|054c\|09cc\|hid.playstation\|hid.sony" |
	tail -10 | indent ||
	printf '    (none)\n'

# ── Diagnosis ─────────────────────────────────────────────────────────────────
printf '\n\033[1;33m[★ Diagnosis]\033[0m\n'
printf '%.0s─' {1..64}
printf '\n'

ISSUES=0

if [[ "$ADAPTER_CONNECTABLE" != "true" ]]; then
	err "CRITICAL [Adapter]" \
		"Connectable=false — page scans not serviced; ${DEVICE_NAME} reconnect impossible"
	ISSUES=$((ISSUES + 1))
fi

if [[ "$MGMT_FAIL_COUNT" -gt 0 ]]; then
	err "CRITICAL [MGMT]" \
		"Failed to set mode (0x03) — firmware rejects SET_BREDR/LE; connectable-setup aborts"
	ISSUES=$((ISSUES + 1))
fi

if [[ -n "$CONTROLLER_MODE" ]]; then
	warn "CONFIG" \
		"ControllerMode=${CONTROLLER_MODE} → triggers failing MGMT command at boot"
	ISSUES=$((ISSUES + 1))
fi

if [[ "$HID_PS_LOADED" -eq 0 ]] && [[ "$HID_SONY_LOADED" -eq 0 ]]; then
	warn "DRIVER" \
		"No HID driver loaded — /dev/input won't appear even if connection succeeds"
	ISSUES=$((ISSUES + 1))
fi

[[ -z "$HID_TARGET_BUS" ]] && {
	if [[ "$ADAPTER_CONNECTABLE" != "true" ]]; then
		warn "HID" "No device bound in HID bus — downstream of connectable failure"
	else
		err "HID" "No device bound in HID bus — HID L2CAP not open (adapter connectable; likely ClassicBondedOnly auth rejection)"
	fi
	ISSUES=$((ISSUES + 1))
}

(((MAC_FIRST & 2) != 0)) && {
	warn "PAIRING" \
		"Locally-administered MAC — atypical; may indicate controller reset or stale bond"
	ISSUES=$((ISSUES + 1))
} || true

printf '\n  %d issue(s) detected.\n' "$ISSUES"

printf '\n  Causal chain (evidence-based):\n'
if [[ "$ADAPTER_CONNECTABLE" != "true" ]]; then
    arrow "Root: Adapter Connectable=false — page scans not serviced; ${DEVICE_NAME} reconnect impossible"
else
    arrow "Adapter Connectable=true — page scans serviced"
fi
if [[ "$MGMT_FAIL_COUNT" -gt 0 ]]; then
    arrow "MGMT mode-set failure(s) detected → firmware rejected SET_BREDR/LE"
    if [[ -n "$CONTROLLER_MODE" ]]; then
        arrow "  ControllerMode=${CONTROLLER_MODE} in main.conf triggered the failing MGMT command"
    fi
    arrow "  → BlueZ connectable-setup aborted → Connectable=false"
fi
if [[ "$ADAPTER_CONNECTABLE" != "true" ]]; then
    if [[ -n "$PSCAN_SERVICE_STATE" ]]; then
        arrow "bluetooth-pscan.service state: ${PSCAN_SERVICE_STATE}"
        arrow "  HCI page scan override: ${HCI_PSCAN_STATE:-unknown}"
    fi
    arrow "${DEVICE_NAME} powers on → sends BR/EDR page scans to ${ADAPTER_MAC:-adapter}"
    arrow "Host not accepting page scans → no response → controller stays in connecting loop"
    arrow "L2CAP HID channels never open → HID profile never activates → no /dev/input"
fi

printf '\n  Recommended actions:\n'
if [[ "$MGMT_FAIL_COUNT" -gt 0 ]] && [[ -n "$CONTROLLER_MODE" ]]; then
    printf '    1.  Comment out ControllerMode in /etc/bluetooth/main.conf\n'
    printf '    2.  sudo systemctl restart bluetooth\n'
fi
printf '    %s  Verify Connectable state:\n' "$( [[ $MGMT_FAIL_COUNT -gt 0 && -n "$CONTROLLER_MODE" ]] && echo 3 || echo 1 )"
printf '        dbus-send --system --print-reply --dest=org.bluez /org/bluez/hci0 \\\n'
printf '            org.freedesktop.DBus.Properties.GetAll string:org.bluez.Adapter1 \\\n'
printf '            | grep -A2 Connectable\n'
if [[ "$ADAPTER_CONNECTABLE" != "true" ]]; then
    if [[ "$PSCAN_SERVICE_STATE" == "active" ]]; then
        printf '    ⚠ bluetooth-pscan.service is active but Connectable is still false\n'
        printf '      → hciconfig pscan may not be effective on this adapter/host\n'
    else
        printf '    Fallback: sudo systemctl enable --now bluetooth-pscan.service\n'
        printf '      (forces page scan via: hciconfig hci0 pscan)\n'
    fi
fi
if [[ -z "$HID_TARGET_BUS" ]] && [[ "$ADAPTER_CONNECTABLE" == "true" ]]; then
    printf '    HID L2CAP absent despite adapter connectable — likely ClassicBondedOnly auth rejection:\n'
    printf '      sudo sed -i '"'"'/^ClassicBondedOnly/d'"'"' /etc/bluetooth/input.conf\n'
    printf '      echo "ClassicBondedOnly=false" | sudo tee -a /etc/bluetooth/input.conf\n'
    printf '      sudo systemctl restart bluetooth\n'
fi
printf '\n'
