#!/usr/bin/env bash
# Initrd LUKS unlock: fall back to the passphrase when the FIDO2 stick is plugged in but not touched.
#
# systemd-cryptsetup 258 maps libfido2's touch timeout to ENOSTR and fails the unit; token-timeout=
# only covers an absent stick. The initrd then waits forever, and the only way out is a power-off,
# which overwrites the crash's AMD reset reason.
#
# A dracut module (initrd only) wraps each rd.luks.uuid unlock unit: if the unlock with the
# command-line options fails, it retries without fido2-* and with tries=0 (passphrase, waits forever).
# Needs a keyslot no token references (luksDump: not listed under Tokens).
#
# Gate: fido2-device= in the running kernel's rd.luks.options, else the module is removed.
# Only the running kernel's initramfs is rebuilt; older GRUB entries are the way back.
#
# See ~/notes/tech/unattended-reset-emergency-console.md
set -euo pipefail

MOD=/usr/lib/dracut/modules.d/90luks-password-fallback

if ! grep -qE '(^| )rd\.luks\.options=[^ ]*fido2-device=' /proc/cmdline; then
  if [[ -d "$MOD" ]]; then
    sudo rm -rf "$MOD"
    sudo dracut -f
    echo "==> No FIDO2 LUKS unlock on the command line, removed $MOD and rebuilt the initramfs"
  fi
  exit 0
fi

sudo mkdir -p "$MOD"

sudo tee "$MOD/module-setup.sh" > /dev/null << 'EOF'
#!/bin/bash
# Installed by chezmoi (run_onchange_after_install-luks-password-fallback.sh).

check() {
    require_binaries systemd-cryptsetup systemd-escape || return 1
    return 0
}

depends() {
    return 0
}

install() {
    local arg uuid unit dropin
    inst_simple "$moddir/luks-fido2-then-password" /usr/bin/luks-fido2-then-password
    for arg in $(< /proc/cmdline); do
        case "$arg" in
            rd.luks.uuid=*) ;;
            *) continue ;;
        esac
        uuid="${arg#rd.luks.uuid=}"
        uuid="${uuid#luks-}"
        unit="systemd-cryptsetup@$(systemd-escape "luks-$uuid").service"
        dropin="${systemdsystemconfdir}/${unit}.d/50-password-fallback.conf"
        inst_dir "${dropin%/*}"
        printf '%s\n' \
            '# Installed by the dracut module 90luks-password-fallback.' \
            '[Service]' \
            'ExecStart=' \
            "ExecStart=/usr/bin/luks-fido2-then-password luks-$uuid" \
            > "${initdir}${dropin}"
    done
}
EOF

sudo tee "$MOD/luks-fido2-then-password" > /dev/null << 'EOF'
#!/bin/sh
# Installed by chezmoi (run_onchange_after_install-luks-password-fallback.sh).
# POSIX sh: it runs in the initrd, which has no Python.
set -u

name="$1"
uuid="${name#luks-}"
dev="/dev/disk/by-uuid/$uuid"
cmdline_file="${CMDLINE_FILE:-/proc/cmdline}"

# rd.luks.options=<uuid>=OPTS wins over a global rd.luks.options=OPTS.
own="" global=""
read -r cmdline < "$cmdline_file"
for arg in $cmdline; do
    case "$arg" in
        rd.luks.options="$uuid"=*) own="${arg#rd.luks.options="$uuid"=}" ;;
        rd.luks.options=????????-????-????-????-????????????=*) ;;
        rd.luks.options=*) global="${arg#rd.luks.options=}" ;;
    esac
done
opts="${own:-$global}"

fallback=""
old_ifs="$IFS"; IFS=,
for o in $opts; do
    case "$o" in
        fido2-*|tries=*|"") ;;
        *) fallback="${fallback:+$fallback,}$o" ;;
    esac
done
IFS="$old_ifs"
fallback="${fallback:+$fallback,}tries=0"

if [ -n "${DRY_RUN:-}" ]; then
    echo "first:    attach $name $dev none ${opts:-<none>}"
    echo "fallback: attach $name $dev none $fallback"
    exit 0
fi

if [ -n "$opts" ]; then
    /usr/bin/systemd-cryptsetup attach "$name" "$dev" none "$opts"
else
    /usr/bin/systemd-cryptsetup attach "$name" "$dev" none
fi && exit 0

echo "FIDO2 unlock of $name failed, asking for the passphrase" >&2
exec /usr/bin/systemd-cryptsetup attach "$name" "$dev" none "$fallback"
EOF

sudo chmod 0755 "$MOD/module-setup.sh" "$MOD/luks-fido2-then-password"
sudo dracut -f
echo "==> Installed $MOD and rebuilt the initramfs for $(uname -r)"
lsinitrd 2>/dev/null | grep -E 'luks-fido2-then-password|50-password-fallback' || \
  echo "==> check with: sudo lsinitrd | grep -E 'luks-fido2-then-password|50-password-fallback'"
