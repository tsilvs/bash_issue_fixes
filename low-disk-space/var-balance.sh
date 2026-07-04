#!/usr/bin/env bash
# Auto btrfs balance for /var. Idle, throttled, safe to interrupt.
# Run via systemd timer (see var-balance.timer). Non-interactive.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
MNT=/var
log() { printf '[balance %s] %s\n' "$(date -u +%FT%TZ)" "$*"; }

# 0. Refuse if balance already running
if btrfs balance status "$MNT" 2>/dev/null | grep -qi 'balance.*running'; then
	log "balance already in progress, exit"
	exit 0
fi

# 1. Trigger only when unallocated fraction is small (else no-op)
#    Parse "Device unallocated" + "Device size" lines.
read -r UNALLOC SIZE < <(
	btrfs filesystem usage "$MNT" 2>/dev/null | awk '
    /Device size:/        { size=$3 }
    /Device unallocated:/ { unalloc=$3 }
    END { gsub(/[A-Za-z]/,"",unalloc); gsub(/[A-Za-z]/,"",size); print unalloc, size }
  '
)
# Fallback if parse fails: proceed (balance -dusage=50 is no-op if nothing qualifies)
UNALLOC=${UNALLOC:-0}
SIZE=${SIZE:-0}
if [ "$SIZE" -gt 0 ] 2>/dev/null; then
	UNALLOC_PCT=$((UNALLOC * 100 / SIZE))
	log "unallocated ${UNALLOC_PCT}% of device"
	if [ "$UNALLOC_PCT" -ge 10 ]; then
		log "enough unallocated space, skip"
		exit 0
	fi
fi

# 2. Run cleanup first (may free enough, removing need to balance)
log "running cleanup.sh"
bash "$(dirname "$0")/cleanup.sh" >/dev/null 2>&1 || true

# 3. Re-check after cleanup
if [ "$SIZE" -gt 0 ] 2>/dev/null; then
	UNALLOC_PCT=$((UNALLOC * 100 / SIZE))
	[ "$UNALLOC_PCT" -ge 10 ] && {
		log "post-cleanup ok, skip balance"
		exit 0
	}
fi

# 4. Balance: relocate data chunks ≥50% full. Safe to interrupt.
#    Bounded to 4h. Idle I/O, low CPU via systemd unit.
log "starting balance -dusage=50 -v"
timeout --signal=SIGINT 4h btrfs balance start -dusage=50 -v "$MNT" \
	>/var/log/btrfs-balance.log 2>&1 ||
	{
		status=$?
		log "balance ended status=$status"
	}
log "balance done"
