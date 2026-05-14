#!/usr/bin/env bash

echo "installing files"
sudo cp /var/mnt/data/myrepo/tsilvs/bash_issue_fixes/bluetooth-pscan.{service,timer} /etc/systemd/system/
echo "daemon reload"
sudo systemctl daemon-reload
echo "enable timer"
sudo systemctl enable --now bluetooth-pscan.timer
echo "start service now"
sudo systemctl start --no-block bluetooth-pscan.service # test it now; --no-block avoids hanging if timer already started it
echo "find connectable"
sudo btmgmt info | grep connectable # should appear in "current settings"
