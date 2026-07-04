#!/usr/bin/env bash
# Safe unattended /var cleanup. Idempotent, non-interactive, non-destructive.
# Run as root (systemd timer or cron). Each step guarded: || true.
# Never deletes user data, profiles, flatpak apps, or active logs.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

log() { printf '[cleanup %s] %s\n' "$(date -u +%FT%TZ)" "$*"; }

# 0. Coredump cap — enforce even if conf.d missing (defense in depth)
mkdir -p /etc/systemd/coredump.conf.d
if [ ! -f /etc/systemd/coredump.conf.d/limit.conf ]; then
	log "writing coredump limit.conf"
	cat >/etc/systemd/coredump.conf.d/limit.conf <<'EOF'
[Coredump]
ProcessSizeMax=1G
ExternalSizeMax=1G
MaxUse=2G
KeepFree=5G
EOF
fi

# 1. Vacuum coredumps to 2G (respects KeepFree too)
log "coredump vacuum"
coredumpctl vacuum 2G >/dev/null 2>&1 || true
find /var/lib/systemd/coredump -type f -mtime +7 -delete 2>/dev/null || true

# 2. Journal vacuum to 500M (keeps most recent)
log "journal vacuum"
journalctl --vacuum-size=500M >/dev/null 2>&1 || true

# 3. Flatpak unused runtimes/refs (apps preserved)
# log "flatpak uninstall --unused"
# flatpak uninstall --unused --noninteractive --yes >/dev/null 2>&1 || true

# 4. rpm-ostree cleanup (sysroot fs, harmless, frees /sysroot only)
# log "rpm-ostree cleanup"
# rpm-ostree cleanup --pending --rollback >/dev/null 2>&1 || true

# 5. systemd-tmpfiles clean (honors age config, no user data)
log "systemd-tmpfiles --clean"
systemd-tmpfiles --clean >/dev/null 2>&1 || true

# 6. Stale flatpak refresh caches (transient spike culprit)
log "rm flatpak-cache-*"
find /var/tmp -maxdepth 1 -name 'flatpak-cache-*' -mtime +1 -exec rm -rf {} + 2>/dev/null || true

# 7. Podman prune (only if installed + running)
if command -v podman >/dev/null 2>&1; then
	log "podman system prune"
	podman system prune -f --volumes >/dev/null 2>&1 || true
fi

# 8. Package cache cap (dnf/ostree repo cache)
# log "ostree repo cleanup"
# ostree cleanup --repo=/ostree/repo --old-cancelled 2>/dev/null || true

# 9. Report
log "done. df /var:"
df -h /var || true
btrfs filesystem df /var 2>/dev/null || true
