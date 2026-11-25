#!/usr/bin/env bash
# Reach NetBird-routed hosts on a network whose LAN uses the same private range
# as home (another router with the same default range, say). Installs:
#
#   /usr/local/sbin/netbird-overlap               away | home | auto | status
#   /etc/NetworkManager/dispatcher.d/91-netbird-overlap   runs `auto` on every up/down
#   /etc/netbird-overlap/home-connections         NM connection names that are home
#                                                 (created empty, never overwritten:
#                                                 the names stay out of this public repo)
#
# Why: NetBird puts its routes in its own table (7120) and looks there only
# after `lookup main suppress_prefixlength 0`, so the local /24 beats its /32
# and traffic to the homelab goes to a stranger's LAN ("No route to host").
# `away` adds two policy rules ahead of NetBird's: WireGuard's own packets
# (fwmark) keep the main table, then NetBird's table is consulted -- its
# default route ignored, so an exit node cannot swallow the local LAN.
# Re-runs automatically when this file changes.
#
# See ~/notes/tech/netbird-overlapping-lan.md
set -euo pipefail

BIN=/usr/local/sbin/netbird-overlap
HOOK=/etc/NetworkManager/dispatcher.d/91-netbird-overlap
CONF_DIR=/etc/netbird-overlap

sudo tee "$BIN" > /dev/null << 'EOF'
#!/usr/bin/env bash
# Installed by chezmoi (run_onchange_after_install-netbird-overlap.sh).
# netbird-overlap away|home|auto|status -- see ~/notes/tech/netbird-overlapping-lan.md
set -euo pipefail

HOME_LIST=/etc/netbird-overlap/home-connections
PRIO_MARK=103   # WireGuard's own packets: main table, as NetBird intends
PRIO_TABLE=104  # then NetBird's routes, ahead of its rule 105 (main first)

log() { logger -t netbird-overlap -- "$*" 2>/dev/null || true; echo "netbird-overlap: $*"; }

# NetBird's fwmark and table, read from its own rule (fallback: its defaults).
netbird_rule() {
    local line
    line=$(ip -4 rule show | grep -m1 -E 'not from all fwmark 0x[0-9a-f]+ lookup [0-9]+' || true)
    MARK=$(sed -nE 's/.*fwmark (0x[0-9a-f]+).*/\1/p' <<<"$line"); MARK=${MARK:-0x1bd00}
    TABLE=$(sed -nE 's/.*lookup ([0-9]+).*/\1/p' <<<"$line");     TABLE=${TABLE:-7120}
}

as_root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }

clear_rules() {
    local p
    for p in $PRIO_MARK $PRIO_TABLE; do
        while ip -4 rule show priority "$p" | grep -q .; do as_root ip -4 rule del priority "$p"; done
    done
}

away() {
    netbird_rule
    clear_rules
    as_root ip -4 rule add priority $PRIO_MARK fwmark "$MARK" lookup main
    as_root ip -4 rule add priority $PRIO_TABLE lookup "$TABLE" suppress_prefixlength 0
    log "away: NetBird routes (table $TABLE) win over the local LAN${1:+ ($1)}"
}

home() {
    clear_rules
    log "home: local LAN wins, NetBird's own order${1:+ ($1)}"
}

# Active NM connections that carry a LAN (not wireguard/loopback/bridges).
active_lans() {
    nmcli -t -f NAME,TYPE connection show --active 2>/dev/null \
        | awk -F: '$NF ~ /^(802-11-wireless|802-3-ethernet)$/ { sub(/:[^:]*$/, ""); print }'
}

auto() {
    local name
    while IFS= read -r name; do
        [ -n "$name" ] || continue
        if [ -r "$HOME_LIST" ] && grep -qxF -- "$name" "$HOME_LIST"; then
            home "on '$name'"; return
        fi
    done < <(active_lans)
    away "not on a home connection"
}

status() {
    netbird_rule
    if ip -4 rule show priority $PRIO_TABLE | grep -q .; then
        echo "mode:     away (NetBird routes win)"
    else
        echo "mode:     home (local LAN wins)"
    fi
    echo "on:       $(active_lans | paste -sd, - || true)"
    local homes=""
    [ -r "$HOME_LIST" ] && homes=$(awk '!/^[[:space:]]*(#|$)/' "$HOME_LIST" | paste -sd, -)
    echo "home is:  ${homes:-(none listed)}"
    echo "netbird:  fwmark $MARK, table $TABLE"
    ip -4 route show table "$TABLE" 2>/dev/null | sed 's/^/  route   /'
    local dst
    for dst in $(ip -4 route show table "$TABLE" 2>/dev/null | awk '$1 != "default" {sub(/\/.*/, "", $1); print $1}'); do
        echo "  $dst -> $(ip -4 route get "$dst" 2>/dev/null | head -1 | grep -oE 'dev [^ ]+')"
    done
}

case "${1:-status}" in
    away)   away "by hand" ;;
    home)   home "by hand" ;;
    auto)   auto ;;
    status) status ;;
    *) echo "usage: netbird-overlap away|home|auto|status" >&2; exit 2 ;;
esac
EOF

sudo tee "$HOOK" > /dev/null << 'EOF'
#!/usr/bin/env bash
# Installed by chezmoi (run_onchange_after_install-netbird-overlap.sh).
# On any connection going up or down: pick away/home from the active LANs.
case "$2" in
    up|down) exec /usr/local/sbin/netbird-overlap auto >/dev/null ;;
esac
EOF

sudo mkdir -p "$CONF_DIR"
if [ ! -e "$CONF_DIR/home-connections" ]; then
    printf '# NetworkManager connection names (one per line) where the homelab is the local LAN.\n' \
        | sudo tee "$CONF_DIR/home-connections" > /dev/null
fi

sudo chmod 755 "$BIN" "$HOOK"
sudo restorecon -R "$BIN" "$HOOK" "$CONF_DIR"
sudo "$BIN" auto

echo "==> Installed $BIN and $HOOK; home connections in $CONF_DIR/home-connections"
