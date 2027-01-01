#!/usr/bin/env bash
# sshd takes keys only: no password, keyboard-interactive or GSSAPI logins. Logins
# between our machines use FIDO keys, so a password would only let someone on
# the LAN guess, and there is no Kerberos for GSSAPI. Re-runs when this file
# changes.
#
# sshd uses the first value it reads, and Fedora's own drop-in is
# 50-redhat.conf, so 10- comes first. Checked with `sshd -t` before the
# reload; a bad config is taken out again rather than left for the next start.
# GSSAPIKeyExchange is Fedora's own option (the gssapi-keyex method). Linux
# only: macOS has an sshd too, but no systemctl.
set -euo pipefail

[ "$(uname -s)" = Linux ] || exit 0
command -v sshd >/dev/null || { echo "  sshd: not installed, nothing to do"; exit 0; }

DROPIN=/etc/ssh/sshd_config.d/10-keys-only.conf
WANT=$'# Installed by chezmoi (run_onchange_after_install-sshd-keys-only.sh).\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nGSSAPIAuthentication no\nGSSAPIKeyExchange no'

if [ "$(sudo cat "$DROPIN" 2>/dev/null)" = "$WANT" ]; then
  echo "  sshd: already keys only"
  exit 0
fi

echo "==> sshd: keys only (sudo)"
printf '%s\n' "$WANT" | sudo tee "$DROPIN" > /dev/null
sudo chmod 0600 "$DROPIN"
if ! sudo sshd -t; then
  sudo rm -f "$DROPIN"
  echo "  sshd -t failed: drop-in removed, sshd unchanged" >&2
  exit 1
fi
if systemctl is-active --quiet sshd; then sudo systemctl reload sshd; fi
