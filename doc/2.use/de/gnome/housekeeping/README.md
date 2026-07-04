# GNOME `gsd-housekeeping` — Low Disk Space Notification + Broken "Examine" Button (Bazzite)

Split out of [`fs/store/low_space/`](../../../fs/store/low_space/README.md) — GNOME-specific notification/UI behavior, not filesystem root cause.

## "<1 GB" notification is truthful, not misreport

`gsd-housekeeping` config:

```
free-percent-notify        0.05   # <5% free
free-size-gb-no-notify     1      # suppress notification if free > 1 GB
```

Second key suppresses warning whenever free > 1 GB — regardless of percentage. Every "<1 GB left" popup means the monitored filesystem (`/var` on ostree/Bazzite) _genuinely_ had <1 GB at that instant.

## Fix broken "Examine" button (flatpak baobab on Bazzite)

`gsd-housekeeping` hardcodes `examine` action → launches `org.gnome.baobab.desktop` via GAppInfo. Flatpak-generated `.desktop` has `--file-forwarding` + `@@u %U @@` markers. gsd doesn't implement flatpak file-forwarding protocol → path mangled into `/usr/bin/flatpak/var` → `Program not found in $PATH`.

Log symptom: `gsd-housekeeping[...]: failed to launch /usr/bin/flatpak/var: Program '/usr/bin/flatpak/var' not found in $PATH`.

### Fix 1 (preferred): user desktop override

`~/.local/share/applications/` searched before flatpak exports (GLib user data dir always first). Drop override with simple `Exec=`, no `--file-forwarding`:

```ini
# ~/.local/share/applications/org.gnome.baobab.desktop
[Desktop Entry]
Type=Application
Name=Disk Usage Analyzer
Comment=Check folder sizes and available disk space
Exec=flatpak run --filesystem=host org.gnome.baobab %U
Icon=org.gnome.baobab
Categories=GTK;GNOME;System;Filesystem;
StartupNotify=true
NoDisplay=false
```

Register + test:

```bash
update-desktop-database ~/.local/share/applications/
gio launch ~/.local/share/applications/org.gnome.baobab.desktop /var
```

Non-root. Survives ostree updates. No layering. `--filesystem=host` grants scan access to all mounts.

### Fix 2: rpm-ostree layer native baobab

```bash
flatpak uninstall org.gnome.baobab   # remove conflict
rpm-ostree install baobab
systemctl reboot
```

Native `/usr/bin/baobab` + `/usr/share/applications/org.gnome.baobab.desktop` with `Exec=baobab %U`. gsd finds native first (`/usr/share` in `XDG_DATA_DIRS`). No flatpak spawn, no file-forwarding issue. Heavier — adds layer, reboot required, conflicts with Bazzite's "no layering" ethos.

### Fix 3: uninstall baobab, use ncdu

```bash
flatpak uninstall org.gnome.baobab
# analyze via terminal:
ncdu -x /var
```

Sidesteps broken button. "Examine" click then no-ops (no app found) or launches Nautilus. Loses GUI.

### Why not gsettings ignore-paths

Adding `/var` to `ignore-paths` kills the notification entirely — loses early warning. Don't.

### Verification

Restart housekeeping to re-fire notification + click "Examine":

```bash
systemctl --user restart org.gnome.SettingsDaemon.Housekeeping.service
```

Check it picks override:

```bash
gio mime inode/directory      # default handler for dirs
desktop-file-validate ~/.local/share/applications/org.gnome.baobab.desktop
```

## Long-term: nag threshold

Optionally lower nag threshold: `gsettings set org.gnome.settings-daemon.plugins.housekeeping free-percent-notify 0.05` (already at 0.05 by default — raising `free-size-gb-no-notify` to e.g. `0` would surface all dips instead of hiding them).
