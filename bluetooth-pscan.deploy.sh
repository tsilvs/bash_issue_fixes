#!/usr/bin/env bash

sudo cp /var/mnt/data/myrepo/tsilvs/bash_issue_fixes/bluetooth-pscan.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now bluetooth-pscan.timer
sudo systemctl start bluetooth-pscan.service # test it now
sudo btmgmt info | grep connectable          # should appear in "current settings"
