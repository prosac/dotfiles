#!/usr/bin/env bash
# Turns off system services these desktops do not use. The sibling of
# enable-system-services.sh; re-runs when this file changes.
#
# - LLMNR (systemd-resolved, port 5355 on every interface): Windows-style name
#   lookup. DNS and mDNS cover what we resolve.
# - gssproxy: Kerberos credentials for NFS and the like. No Kerberos here.
#
# The user-level ones are files: the abrt applet's autostart entry is hidden in
# dot_config/autostart, obex (Bluetooth file transfer) is masked in
# dot_config/systemd/user. Both take effect at the next login.
set -euo pipefail

LLMNR_DROPIN=/etc/systemd/resolved.conf.d/10-no-llmnr.conf
if [ "$(cat "$LLMNR_DROPIN" 2>/dev/null)" != "$(printf '[Resolve]\nLLMNR=no')" ]; then
  echo "==> LLMNR off (sudo)"
  sudo mkdir -p "$(dirname "$LLMNR_DROPIN")"
  printf '[Resolve]\nLLMNR=no\n' | sudo tee "$LLMNR_DROPIN" > /dev/null
  sudo systemctl restart systemd-resolved
else
  echo "  LLMNR: already off"
fi

if systemctl is-enabled --quiet gssproxy.service 2>/dev/null \
   || systemctl is-active --quiet gssproxy.service 2>/dev/null; then
  echo "==> disabling gssproxy (sudo)"
  sudo systemctl disable --now gssproxy.service
else
  echo "  gssproxy: already off"
fi
