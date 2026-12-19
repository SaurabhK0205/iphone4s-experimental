#!/bin/bash
set -e

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

echo "=========================================================="
echo " Starting PhysicalAgent: iPhone 4S Desk Companion"
echo "=========================================================="

# 1. Check device connection
if ! ideviceinfo -s >/dev/null 2>&1; then
    echo "[!] Error: iPhone 4S not detected on USB. Please plug it in."
    exit 1
fi
echo "[+] iPhone 4S detected on USB."

# 2. Check/Start SSH iproxy (port 2222 -> 22)
if ! pgrep -fl "iproxy 2222 22" >/dev/null; then
    echo "[+] Starting iproxy for SSH (port 2222 -> 22)..."
    nohup iproxy 2222 22 >/tmp/iproxy_ssh.log 2>&1 &
    sleep 1
else
    echo "[+] SSH iproxy already running on port 2222."
fi

# 3. Check/Start Companion API iproxy (port 5555 -> 5000)
if ! pgrep -fl "iproxy 5555 5000" >/dev/null; then
    echo "[+] Starting iproxy for Companion API (port 5555 -> 5000)..."
    nohup iproxy 5555 5000 >/tmp/iproxy_companion.log 2>&1 &
    sleep 1
else
    echo "[+] Companion API iproxy already running on port 5555."
fi

# 4. Ensure PhysicalAgent.app is running on the iPhone
echo "[+] Ensuring PhysicalAgent is running on iPhone screen..."
SSH_KEY="${COMPANION_SSH_KEY:-$HOME/.ssh/id_rsa_iphone}"
SSH_KEY="${SSH_KEY/#\~\//$HOME/}"
KNOWN_HOSTS_FILE="${COMPANION_KNOWN_HOSTS:-$HOME/.ssh/iphone_known_hosts}"
KNOWN_HOSTS_FILE="${KNOWN_HOSTS_FILE/#\~\//$HOME/}"
if [ ! -f "$KNOWN_HOSTS_FILE" ]; then
    echo "ERROR: iPhone SSH known_hosts file not found at $KNOWN_HOSTS_FILE" >&2
    echo "Start iproxy 2222 22 (USB), scan to a temp file, verify the SHA256 fingerprint against /etc/ssh/ssh_host_*_key.pub on the device, and install only the verified key line:" >&2
    echo "  ssh-keyscan -p 2222 127.0.0.1 > /tmp/iphone_usb_keys.pub && ssh-keygen -lf /tmp/iphone_usb_keys.pub" >&2
    echo "  # Replace <VERIFIED_BASE64_KEY> below with the exact base64 key field from /etc/ssh/ssh_host_rsa_key.pub on the device:" >&2
    echo "  grep -F '<VERIFIED_BASE64_KEY>' /tmp/iphone_usb_keys.pub >> \"$KNOWN_HOSTS_FILE\" && chmod 600 \"$KNOWN_HOSTS_FILE\"" >&2
    echo "If using Wi-Fi fallback (192.168.0.158:22), scan and verify that endpoint too before enrolling." >&2
    exit 1
fi
ssh -i "$SSH_KEY" -p 2222 -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$KNOWN_HOSTS_FILE" root@127.0.0.1 \
    "killall -0 PhysicalAgent 2>/dev/null || uiopen physicalagent://" >/dev/null 2>&1 || {
    echo "WARNING: SSH launch check failed (verify PhysicalAgent is running or check $KNOWN_HOSTS_FILE for host key changes)." >&2
}

sleep 1

# 5. Launch Interactive Companion CLI via local virtual environment
"$DIR/.venv/bin/python3" desk_companion.py
