# Linux Desktop Issue Fixes

A collection of diagnostic scripts and workarounds for Linux desktop issues.

## Structure

### `bluetooth-hid/`

Bluetooth HID device diagnostics and fixes (e.g. PlayStation controllers).

| File                 | Description                                                                  |
| -------------------- | ---------------------------------------------------------------------------- |
| `diag.sh`            | Structured Bluetooth device diagnostic report                                |
| `fix-playstation.sh` | Enables `hid-playstation` and disables `ClassicBondedOnly`                   |
| `deploy.sh`          | Installs udev rule for persistent page-scan fix                              |
| `99-bt-pscan.rules`  | **udev rule** — fires `btmgmt connectable on` when hci\* appears (preferred) |
| `pscan.service`      | Legacy systemd service (kept as alternative)                                 |
| `pscan.timer`        | Legacy systemd timer (kept as alternative)                                   |

**Usage:**

```bash
./bluetooth-hid/diag.sh "Wireless Controller"
sudo ./bluetooth-hid/fix-playstation.sh
sudo ./bluetooth-hid/deploy.sh
```

### `gsconnect-vpn/`

GSConnect + VPN connectivity diagnostics and LAN bypass.

| File                       | Description                                                  |
| -------------------------- | ------------------------------------------------------------ |
| `diag.sh`                  | Layered diagnostic report for GSConnect over VPN             |
| `deploy.sh`                | Installs NetworkManager dispatcher to keep LAN traffic local |
| `lan-bypass.dispatcher.sh` | NM dispatcher script run by `deploy.sh`                      |
| `lan-bypass.service`       | systemd service for the LAN bypass (optional)                |

**Usage:**

```bash
./gsconnect-vpn/diag.sh 192.168.1.42
sudo ./gsconnect-vpn/deploy.sh
```

### `pipewire/`

PipeWire audio configuration fixes.

| File                              | Description                                                    |
| --------------------------------- | -------------------------------------------------------------- |
| `fix-autogain.sh`                 | Disables autogain by whitelisting system volume in WirePlumber |
| `51-whitelist-system-volume.conf` | WirePlumber config applied by `fix-autogain.sh`                |

**Usage:**

```bash
./pipewire/fix-autogain.sh
```

### `qemu/`

QEMU/libvirt image permission fixes.

| File                 | Description                                               |
| -------------------- | --------------------------------------------------------- |
| `fix-permissions.sh` | Fixes SELinux contexts, ACLs, and ownership for VM images |

**Usage:**

```bash
source qemu/fix-permissions.sh
qemu.permissions.fix /path/to/disk.qcow2
```

### `usb/`

USB host controller reset utility.

| File             | Description                                                   |
| ---------------- | ------------------------------------------------------------- |
| `reset-hosts.sh` | Resets all USB host controllers (useful after faulty devices) |

**Usage:**

```bash
sudo ./usb/reset-hosts.sh
```

### `terminal/`

Terminal launcher wrapper.

| File             | Description                                          |
| ---------------- | ---------------------------------------------------- |
| `xdg-wrapper.sh` | Wrapper around `xdg-terminal-exec` for compatibility |

**Usage:**

```bash
./terminal/xdg-wrapper.sh -e htop
```

### `lib/`

Shared diagnostic helpers.

| File      | Description                                                         |
| --------- | ------------------------------------------------------------------- |
| `diag.sh` | Shared output helpers (`section`, `row`, `ok`, `warn`, `err`, etc.) |

> **Note:** `lib/diag.sh` is sourced by diagnostic scripts and should **not** be run directly.
