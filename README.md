# 👻 ghost-me

A modular, single-command Linux privacy and session-reset script designed for bare-metal daily drivers (Debian, Linux Mint, Parrot OS, Ubuntu). 

Instead of relying on heavy, black-box anonymizers that frequently mangle `iptables`, `ghost-me` executes a clean, transparent order of operations: surgically sanitizing browsers, scrubbing local system traces, rotating your local network identity (MAC & hostname), hopping to a random Mullvad WireGuard tunnel, restarting Tor, and verifying your new exit node—all in one shot.

---

## ✨ Features

* **Surgical Browser Sanitization (Firefox & Tor Browser):** Wipes tracking databases, cookies, cache, telemetry, and session restores while keeping your extensions, themes, and hardened `prefs.js`/`user.js` configurations intact.
* **Local Trace & Clipboard Scrubbing:** Clears `~/.cache`, bash history, `less`/`nano` history, recently used file logs, and both X11 clipboards (`clipboard` and `primary`).
* **Local Identity Rotation:** Randomizes your system hostname and spoofs your network interface's MAC address via `macchanger`, cleanly handing the interface back to `NetworkManager` to pull a fresh DHCP lease.
* **Random WireGuard Hopping:** Tears down any active WireGuard interface and spins up a randomly selected `.conf` file from your Mullvad config pool.
* **DNS & Tor Refresh:** Flushes systemd-resolved DNS caches and restarts `tor@default.service` so fresh circuits are built over the new tunnel.
* **X11 / IBus Recovery:** Automatically refreshes X11 local auth and respawns `ibus-daemon` after the hostname change and cache wipe so web browsers don't lose keyboard input.
* **Live Verification:** Prints your new hostname, new MAC address, and queries Mullvad's connection check endpoint to confirm you are live and not leaking.

---

<img width="100%" alt="1" src="https://github.com/user-attachments/assets/78abe31a-ecbe-445b-8faf-a55ec7db60c0" />

---

## 🛠️ Prerequisites

Ensure you have the required utilities installed:

```bash
sudo apt update
sudo apt install wireguard-tools openresolv macchanger xclip tor curl
```

> **Note on conflicting VPNs:** If you previously used another VPN client with a background daemon/killswitch (such as `nordvpnd`), disable and mask it before using `ghost-me`, otherwise its firewall rules may blackhole your connection during interface swaps:
> ```bash
> sudo systemctl disable --now nordvpnd.service nordvpnd.socket
> ```

---

## ⚙️ Installation & Configuration

### 1. Set Up Your WireGuard Configs
Download your WireGuard `.conf` files from Mullvad (or any WireGuard provider) and move them into `/etc/wireguard/mullvad/` with root-only permissions:

```bash
sudo mkdir -p /etc/wireguard/mullvad
sudo mv ~/Downloads/*.conf /etc/wireguard/mullvad/
sudo sh -c 'chmod 600 /etc/wireguard/mullvad/*.conf'
```
*(Using `sudo sh -c` ensures wildcard expansion works properly inside `zsh` and `bash` since `/etc/wireguard` is root-only.)*

**IPv6 Disabled on Your System?**
If you disable IPv6 at the kernel/sysctl level, `wg-quick` will fail when Mullvad's default configs try to assign IPv6 addresses and routes. Strip IPv6 from all configs in one command:

```bash
sudo sh -c 'sed -i -E "s/, *[0-9a-fA-F:]+(\/[0-9]+)?//g" /etc/wireguard/mullvad/*.conf'
```

### 2. Configure Your Paths & Interface
Before installing the script, open `ghost-me` and edit the configuration block at the top to match your machine:

```bash
IFACE="enp13s0"
WG_DIR="/etc/wireguard/mullvad"
FF_ROOT="$HOME/.mozilla/firefox"
FF_PROFILE="$FF_ROOT/YOUR_PROFILE_HERE.default-esr"
```

* **Network Interface (`IFACE`):** Run `ip -br link` to find your active Ethernet or Wi-Fi interface name (e.g., `eth0`, `enp13s0`, `wlan0`).
* **Firefox Profile (`FF_PROFILE`):** Every Firefox installation generates a unique random string for its profile folder. Find yours by running:
  ```bash
  ls -la ~/.mozilla/firefox/
  ```
  Look for the folder ending in `.default-esr` or `.default-release` and update `FF_PROFILE` accordingly.
* **Tor Browser Path:** The script automatically checks the standard Debian/Ubuntu/Mint repo paths (`torbrowser-launcher`) as well as a manual `$HOME/Tor Browser/` extraction:
  * `~/.local/share/torbrowser/tbb/x86_64/tor-browser/Browser/TorBrowser/Data/Browser`
  * `~/.local/share/torbrowser/tbb/x86_64/tor-browser_en-US/Browser/TorBrowser/Data/Browser`
  * `~/Tor Browser/Browser/TorBrowser/Data/Browser`
  
  If you extracted the official `.tar.gz` package to a custom directory, add your path to the `for candidate in ...` loop in Step 2 of the script.

### 3. Install to `/usr/local/bin`
Drop the script into `/usr/local/bin/` without a file extension so you can invoke it from anywhere like a native command:

```bash
sudo cp ghost-me /usr/local/bin/ghost-me
sudo chmod +x /usr/local/bin/ghost-me
```

---

## 🚀 Usage

Close Firefox and Tor Browser, then run `ghost-me` **as your normal user** (do **not** run `sudo ghost-me`—the script needs your normal `$HOME` variable to locate your browser profiles and caches, and will prompt for `sudo` internally):

```bash
ghost-me
```

---

## 🔍 Deep Dive: How the Firefox Sanitizer Works

Most privacy scripts either wipe the entire `~/.mozilla` directory (forcing you to reinstall extensions and reconfigure `about:config` every time) or rely on basic cache cleaners that miss tracking databases.

`ghost-me` takes a surgical approach:

### What It Wipes (and Why)
* **SQLite Databases (`*.sqlite*`):** Removes `cookies`, `places` (browsing history & bookmarks DB), `favicons`, `formhistory`, `permissions`, `content-prefs`, `storage`, `webappsstore`, `bounce-tracking-protection`, and `suggest` along with their `-wal`/`-shm` write-ahead logs.
* **Session Restore (`sessionstore.jsonlz4`, `sessionstore-backups/`):** Prevents Firefox from quietly caching or reopening your previous tabs and URLs.
* **Telemetry & Crash Data:** Deletes `Crash Reports`, `Pending Pings`, `datareporting`, `minidumps`, and `shield-preference-experiments.json`.
* **Temporary Storage & Media Plugins:** Scrubs `storage/temporary`, `storage/permanent`, `gmp-*` (Widevine/OpenH264), and `~/.cache/mozilla/`.
* **Certs & Key Store (`cert9.db`, `key4.db`, `logins.json`):** Wipes stored certificates and saved credentials.
  > **Want to keep saved passwords?** Simply comment out or delete the `key4.db`, `logins.json`, and `logins-backup.json` lines in Step 1. *(Note: Deleting `key4.db` without deleting `logins.json` will leave saved passwords undecryptable.)*

### What It Leaves Intact
* **`prefs.js` & `user.js`:** All of your `about:config` tweaks, Arkenfox hardening, and UI preferences stay untouched.
* **`extensions/` & `extensions.json`:** Your installed add-ons (e.g., uBlock Origin, NoScript) remain installed and ready to go on next launch.

---

## ⚠️ Disclaimer

This script is intended for personal privacy, network hygiene, and educational tinkering on systems you own. Always verify your network interface name and backup your browser profiles before running automated cleanup scripts for the first time.
