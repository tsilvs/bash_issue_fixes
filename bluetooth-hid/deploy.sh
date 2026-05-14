#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "installing files"
sudo cp "${SCRIPT_DIR}/pscan.service" /etc/systemd/system/bluetooth-pscan.service
sudo cp "${SCRIPT_DIR}/pscan.timer" /etc/systemd/system/bluetooth-pscan.timer
echo "daemon reload"
sudo systemctl daemon-reload
echo "enable timer"
sudo systemctl enable --now bluetooth-pscan.timer
echo "start service now"
sudo systemctl start --no-block bluetooth-pscan.service # test it now; --no-block avoids hanging if timer already started it
echo "find connectable"
sudo btmgmt info | grep connectable # should appear in "current settings"
