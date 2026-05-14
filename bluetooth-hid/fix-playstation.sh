#!/usr/bin/env bash
# fix-playstation.sh — Enable hid-playstation and allow HID reconnect without re-auth
# Usage: sudo ./fix-playstation.sh

echo "hid-playstation" | sudo tee /etc/modules-load.d/hid-playstation.conf

# ClassicBondedOnly=true (default) rejects HID L2CAP reconnect if bond re-auth fails,
# leaving ACL up but UHID device destroyed. Disable to allow HID without re-auth.
if grep -q '^ClassicBondedOnly' /etc/bluetooth/input.conf 2>/dev/null; then
	sudo sed -i 's/^ClassicBondedOnly=.*/ClassicBondedOnly=false/' /etc/bluetooth/input.conf
elif grep -q '^\[General\]' /etc/bluetooth/input.conf 2>/dev/null; then
	sudo sed -i '/^\[General\]/a ClassicBondedOnly=false' /etc/bluetooth/input.conf
else
	printf '[General]\nClassicBondedOnly=false\n' | sudo tee /etc/bluetooth/input.conf
fi
sudo systemctl restart bluetooth
