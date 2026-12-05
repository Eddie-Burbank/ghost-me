#!/bin/bash
# ghost-me: Full session sanitizer, identity swap, and WireGuard hopper
# Run as your normal user (NOT with sudo) so $HOME resolves correctly.

set -u

# --- Configuration ---
IFACE="enp13s0"
WG_DIR="/etc/wireguard/mullvad"          # Put your Mullvad .conf files here
FF_ROOT="$HOME/.config/mozilla/firefox"
FF_PROFILE="$FF_ROOT/b3kpk5nh.default-release"

# --- 0. Pre-flight checks ---
if [[ $EUID -eq 0 ]]; then
    echo "Run this as your normal user, not root (it uses sudo internally)."
    exit 1
fi

if pgrep -x "firefox|firefox-esr|firefox\.real" >/dev/null; then
    echo "Close Firefox and Tor Browser first, ya goose."
    exit 1
fi

# Cache sudo credentials once up front so it doesn't prompt mid-script
sudo -v || exit 1

echo "[*] Initiating ghost-me sequence..."

# --- 1. Sanitize Firefox ---
if [[ -d "$FF_PROFILE" ]]; then
    # SQLite state
    rm -f "$FF_PROFILE"/{bounce-tracking-protection,content-prefs,cookies,favicons,formhistory,permissions,places,protections,storage,storage-sync-v2,webappsstore,domain_to_categories,suggest,chat-store}.sqlite*
    # Cert & key store (remove key4.db + logins lines if you want to keep saved passwords)
    rm -f "$FF_PROFILE"/{cert9.db,key4.db,logins.json,logins-backup.json}
    # Session restore
    rm -f  "$FF_PROFILE"/{sessionstore.jsonlz4,sessionCheckpoints.json}
    rm -rf "$FF_PROFILE/sessionstore-backups"
    # Root-level report/telemetry dirs
    rm -rf "$FF_ROOT/Crash Reports" "$FF_ROOT/Pending Pings" "$FF_ROOT/Profile Groups"
    # Profile directories
    rm -rf "$FF_PROFILE"/{bookmarkbackups,browser-extension-data,crashes,datareporting,extension-dnr,extension-store,extension-store-menus,minidumps,security_state,settings,gmp-gmpopenh264,gmp,gmp-widevinecdm,extension-store-userscripts,saved-telemetry-pings}
    rm -rf "$FF_PROFILE/storage"/{temporary,permanent,to-be-removed}
    # JSON / misc state
    rm -f "$FF_PROFILE"/{xulstore.json,times.json,shield-preference-experiments.json,handlers.json,containers.json,broadcast-listeners.json,search.json.mozlz4,pkcs11.txt,enumerate_devices.txt,serviceworker.txt}
    # Cache
    rm -rf "$HOME/.cache/mozilla/"
    echo "[+] Firefox sanitized."
else
    echo "[!] Firefox profile not found at $FF_PROFILE — skipping."
fi

# --- 2. Sanitize Tor Browser (auto-detects repo or manual install) ---
TB_BASE=""
for candidate in \
    "$HOME/.local/share/torbrowser/tbb/x86_64/tor-browser/Browser/TorBrowser/Data/Browser" \
    "$HOME/.local/share/torbrowser/tbb/x86_64/tor-browser_en-US/Browser/TorBrowser/Data/Browser" \
    "$HOME/Tor Browser/Browser/TorBrowser/Data/Browser"; do
    if [[ -d "$candidate/profile.default" ]]; then
        TB_BASE="$candidate"
        break
    fi
done

if [[ -n "$TB_BASE" ]]; then
    TB_PROFILE="$TB_BASE/profile.default"
    rm -f "$TB_PROFILE"/{bounce-tracking-protection,content-prefs,cookies,favicons,formhistory,permissions,places,protections,storage,storage-sync-v2,webappsstore,chat-store}.sqlite*
    rm -f  "$TB_PROFILE"/{sessionstore.jsonlz4,sessionCheckpoints.json}
    rm -rf "$TB_PROFILE/sessionstore-backups"
    rm -rf "$TB_PROFILE"/{bookmarkbackups,browser-extension-data,crashes,datareporting,extension-dnr,extension-store,extension-store-menus,minidumps,security_state,settings}
    rm -rf "$TB_PROFILE/storage"/{temporary,permanent,to-be-removed}
    rm -f "$TB_PROFILE"/{xulstore.json,times.json,shield-preference-experiments.json,handlers.json,containers.json,broadcast-listeners.json,search.json.mozlz4,pkcs11.txt,enumerate_devices.txt}
    rm -rf "$TB_BASE/Caches"
    rm -rf "$TB_BASE/Profile Groups"
    echo "[+] Tor Browser sanitized ($TB_BASE)."
else
    echo "[!] Tor Browser profile not found — skipping."
fi

# --- 3. Basic Traces & Clipboard ---
rm -rf "$HOME/.cache/"*
rm -f  "$HOME/.lesshst"
rm -rf "$HOME/.local/share/nano"
rm -f  "$HOME/.local/share/recently-used.xbel"
truncate -s 0 "$HOME/.bash_history"
history -c 2>/dev/null || true

# Wipe X11 clipboard if xclip is installed
if command -v xclip >/dev/null 2>&1; then
    xclip -selection clipboard < /dev/null 2>/dev/null || true
    xclip -selection primary < /dev/null 2>/dev/null || true
fi
echo "[+] Local traces and clipboard cleared."

# --- 4. Stop Tor Service & Drop Active WireGuard ---
sudo systemctl stop tor@default.service
echo "[+] Tor service stopped."

ACTIVE_WGS=$(sudo wg show interfaces 2>/dev/null)
for wg_if in $ACTIVE_WGS; do
    # Try bringing down via config in WG_DIR first, fallback to wg-quick by name
    if sudo test -f "$WG_DIR/${wg_if}.conf"; then
        sudo wg-quick down "$WG_DIR/${wg_if}.conf" >/dev/null 2>&1
    else
        sudo wg-quick down "$wg_if" >/dev/null 2>&1 || sudo ip link delete "$wg_if" 2>/dev/null
    fi
    echo "[+] Dropped active WireGuard tunnel: $wg_if"
done

# --- 5. Spoof MAC & Randomize Hostname ---
NEW_HOST="host-$(openssl rand -hex 3)"
sudo ip link set "$IFACE" down
sleep 2
sudo hostnamectl set-hostname "$NEW_HOST"
sudo macchanger -r "$IFACE" | grep -E "New MAC"
sleep 2
sudo ip link set "$IFACE" up

echo "[*] Waiting for $IFACE to get a link/IP..."
sleep 4

# --- 6. Spin Up Random Mullvad WireGuard Tunnel ---
NEW_CONF=$(sudo find "$WG_DIR" -maxdepth 1 -type f -name "*.conf" 2>/dev/null | shuf -n 1)
if [[ -n "$NEW_CONF" ]]; then
    sudo wg-quick up "$NEW_CONF" >/dev/null
    echo "[+] Connected to new WireGuard tunnel: $(basename "$NEW_CONF" .conf)"
else
    echo "[!] No .conf files found in $WG_DIR — skipping WireGuard swap."
fi

# --- 7. Flush DNS & Restart Tor ---
sudo resolvectl flush-caches 2>/dev/null || true
sudo systemctl start tor@default.service
echo "[+] DNS flushed and Tor service started."

# --- 8. Refresh X11 auth for the new hostname and cleanly respawn IBus ---
xhost +SI:localuser:"$USER" >/dev/null 2>&1 || true
ibus restart 2>/dev/null || (pkill -f ibus-daemon 2>/dev/null; sleep 1; ibus-daemon -drx)

# --- 9. Live Verification ---
echo "----------------------------------------"
echo "Hostname : $(hostname)"
echo "MAC Addr : $(cat /sys/class/net/"$IFACE"/address)"
echo -n "Mullvad  : "
curl -s --max-time 8 https://am.i.mullvad.net/connected || echo "Check timed out (network may still be settling)"
echo "----------------------------------------"
