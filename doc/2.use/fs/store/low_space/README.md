# Low Disk Space / Chromium SIGBUS Crashes — Bazzite (ostree + btrfs + LUKS)

## Symptom

- GNOME "Low Disk Space" popup reading "<1 GB left" on `/var`, despite `df` showing a multi-GB free buffer moments later.
- Chromium, Ferdium, Blockbench crash with `SIGBUS` / `writev: No space left on device (28)`.
- auditd suspends logging: `Audit daemon has no space left on logging partition`.
- `rpm-ostree cleanup` and standard `du` sweeps of `/` do **not** fix it.

## Root Cause

### Two pooled numbers illusion

Boot drive holds **separate** LUKS + btrfs filesystems:

| Partition        | Mount                      | Role                  | Free            | State       |
| ---------------- | -------------------------- | --------------------- | --------------- | ----------- |
| ostree root      | `/sysroot`, `/etc`         | immutable OS image    | ample           | fine        |
| var partition    | `/var` (incl. `/var/home`) | apps, profiles, logs  | small buffer, >90% full | **problem** |
| secondary data   | `/var/mnt/data`            | bulk storage          | ample           | fine        |

Every app, profile, flatpak, log lives on `/var`. Summing free space across filesystems that cannot share space produces the "~60 GB left" illusion.

### Why common fixes miss

- `rpm-ostree cleanup` frees `/sysroot` — wrong filesystem.
- `du` of `/` confuses because ostree splits mounts across `/sysroot`, `/etc`, `/var`.
- `composefs / 100%` is cosmetic — normal for ostree/composefs, ignore.

### Crash cascade (observed during one incident)

1. Write burst / crash fills `/var` transiently.
2. Chromium/Ferdium die with **SIGBUS** — mmap'd profile/SQLite page write fails on full btrfs. Crashpad itself logs `writev: No space left on device (28)`.
3. auditd suspends logging.
4. Failed temp files unlink → space "returns" → looks fine when checked later.

### "<1 GB" is truthful, not misreport

GNOME's `gsd-housekeeping` notification (`free-size-gb-no-notify 1`) suppresses the warning whenever free > 1 GB — every "<1 GB left" popup means `/var` _genuinely_ had <1 GB at that instant. Notification target = `/var`. GNOME-specific config + the broken "Examine" button fix (Bazzite) split out to [`de/gnome/housekeeping/`](../../../de/gnome/housekeeping/README.md).

### Prime suspect: coredump storm

- An Electron app (here: `blockbench`) SEGV on launch (Wayland init bug — `Failed to connect to Wayland display` — crashes every launch).
- `systemd-coredump` starts processing immediately.
- `/etc/systemd/coredump.conf`: all defaults, no overrides. Modern systemd defaults: `ProcessSizeMax=32G`, `ExternalSizeMax=32G`.
- ~75 s later: `Cannot store coredump ... No space left on device`. Free-buffer drain / ~75 s ≈ drive write speed. Fits.

Chain: electron app crash → coredump writes up to 32G into `/var/lib/systemd/coredump` → eats entire free buffer → GNOME snapshots "<1 GB left" → Chromium/Ferdium mmap writes SIGBUS → they crash → more 32G core attempts → cascade. Temp core unlinked on failure → space returns → `df` shows free buffer again.

### Consumers on `/var` (observed distribution)

| Path                         | Share                       |
| ---------------------------- | --------------------------- |
| `/var/home/<user>`           | bulk (~half of `/var`)      |
| `/var/lib/flatpak`           | large (~15%)                |
| `/var/home/<user>/.var/app`  | large (~15%)                |
| `/var/log`                   | few GB (journal dominates)  |
| `/var/home/linuxbrew`        | several GB                  |
| `/var/home/<user>/.config/chromium` | several GB          |

### btrfs internal state (`/var`)

```
Data,single:      ~96% used
Metadata,DUP:      ~80% used
Device unallocated: small fraction of device
```

Data chunks ~96% internally full → statfs free shrinks toward chunk-internal slack only → transient ENOSPC under bursts.

## Fixes — non-destructive, ranked

### 1. Cap coredumps (stop cascade amplifier)

```bash
sudo mkdir -p /etc/systemd/coredump.conf.d
sudo tee /etc/systemd/coredump.conf.d/limit.conf <<'EOF'
[Coredump]
ProcessSizeMax=1G
ExternalSizeMax=1G
MaxUse=2G
KeepFree=5G
EOF
```

No daemon restart needed — read per-crash.

### 2. Stop crash-looping Electron app

Wayland init bug (`Failed to connect to Wayland display`) triggers the whole cascade. Fix launch env or stop using it.

### 3. Enable zstd compression on `/var`

`/var` mounts **without** `compress` (checked: `rw,relatime,seclabel,ssd,discard=async,space_cache=v2,subvolid=5,subvol=/`). Chromium profiles, electron apps, brew compress ~30–50%.

```bash
# verify fstab line first
sudo sed -i 's|\(.* /var btrfs [^ ]*\)|\1,compress=zstd:1|' /etc/fstab
sudo mount -o remount,compress=zstd:1 /var
# recompress existing data, worst offenders first (safe, online):
sudo btrfs filesystem defragment -r -czstd /var/lib/flatpak /var/home/<user>/.var /var/home/<user>/.config
```

Likely recovers tens of GB. Biggest single lever.

### 4. Flatpak dead weight

```bash
flatpak uninstall --unused
```

Large flatpak repo usually holds stale runtimes.

### 5. Journal vacuum

```bash
sudo journalctl --vacuum-size=500M   # several GB back
```

### 6. Btrfs chunk compaction

Prevents transient ENOSPC — data chunks ~96% internally full, small unallocated fraction.

```bash
sudo btrfs balance start -dusage=50 /var
```

### 7. Profile copies (dedup)

History shows `chromium.profile.copy Fam` — multi-GB-class duplicates. Run `chromium.profile.ls`, drop stale copies. Make copy script use `cp -a --reflink=always` (btrfs → copies cost ~0 until diverge).

### 8. Long-term

- Move bulk data (`/var/home` media, brew) to secondary data drive via symlink/bind-mount.
- GNOME notification nag threshold tuning: see [`de/gnome/housekeeping/`](../../../de/gnome/housekeeping/README.md).

## Automation (unattended)

Scripts + systemd units live in repo at `low-disk-space/`:

```
low-disk-space/
├── cleanup.sh              safe unattended cleanup (idempotent, `|| true`)
├── var-balance.sh          gated idle btrfs balance (≤4h, threshold-skip)
├── var-cleanup.service     oneshot, Nice=19, IOSchedulingClass=idle, CPUQuota=20%
├── var-cleanup.timer       weekly, Persistent=true
├── var-balance.service     oneshot, Nice=19, idle, CPUQuota=10%, TimeoutStartSec=6h
└── var-balance.timer       monthly, Persistent=true
```

Install:

```bash
sudo install -m755 low-disk-space/cleanup.sh        /usr/local/sbin/var-cleanup.sh
sudo install -m755 low-disk-space/var-balance.sh    /usr/local/sbin/var-balance.sh
sudo install -m644 low-disk-space/var-cleanup.service  /etc/systemd/system/
sudo install -m644 low-disk-space/var-cleanup.timer   /etc/systemd/system/
sudo install -m644 low-disk-space/var-balance.service /etc/systemd/system/
sudo install -m644 low-disk-space/var-balance.timer   /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now var-cleanup.timer var-balance.timer
```

### Auto-balance strategies

1. **Threshold-gate** (`var-balance.sh`): parse `btrfs filesystem usage` for `Device unallocated` pct. Skip if ≥10% unallocated. Cheap no-op otherwise.
2. **Cleanup-first**: run `cleanup.sh` before balance. Freed space may remove need to balance. Saves write-amplification.
3. **Low `-dusage`**: `-dusage=50` relocates only chunks ≥50% full. Cheap, safe. Raise to 75/90 over multiple runs if needed. Never unbounded.
4. **`timeout` guard**: `timeout --signal=SIGINT 4h` → graceful. btrfs preserves partial progress on cancel. No stranded state.
5. **Idempotent / safe-interrupt**: `btrfs balance pause`/`cancel` preserve work. Power-loss mid-balance is fine (journal replays).
6. **Throttle via systemd**: `Nice=19`, `IOSchedulingClass=idle`, `CPUQuota=10%`, `ConditionACPower=true`. Invisible to user.
7. **Skip-if-running**: `btrfs balance status` check at script start prevents overlap (timer drift, manual run).
8. **Cadence**: cleanup weekly (cheap, high value), balance monthly (expensive, rare need). Decouple — balance not weekly to avoid wear.
9. **Log**: `btrfs-balance.log` for post-mortem. Timer status via `systemctl status var-balance`.
10. **Escalation ladder** (optional, manual only): if `-dusage=50` insufficient after N runs, next run use `-dusage=75`. Never auto-escalate unattended.

Avoid:
- `-dusage=100` (relocates everything — hours, I/O storm, no safety gain).
- Balance on battery.
- Balance + zstd defrag in same window (double write amp). Stagger: cleanup+balance weekly Tue 03:00, defrag monthly 1st 04:00.

## Notes

- `composefs / 100%` is cosmetic — normal for ostree/composefs, ignore.
- `/boot` and `/boot/efi` not implicated.
- `/tmp` and `/dev/shm` are tmpfs — not implicated.

## GNOME notification + "Examine" button

GNOME-specific `gsd-housekeeping` notification behavior + broken "Examine" button (flatpak baobab, Bazzite) fixes: see [`de/gnome/housekeeping/`](../../../de/gnome/housekeeping/README.md).
