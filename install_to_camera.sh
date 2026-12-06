#!/bin/bash
set -e

echo "=========================================="
echo "    Droprcam Network Installation Script  "
echo "=========================================="

if [ ! -f "droprcam" ]; then
    echo "[-] Error: 'droprcam' binary not found!"
    echo "    Please run ./setup.sh to build it first."
    exit 1
fi

ROOT_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
IE_SRC="$ROOT_DIR/../Dropcam-Rooter/ie_auto.sh"

if [ ! -f "$IE_SRC" ]; then
    echo "[-] Error: Patched boot script not found at $IE_SRC"
    exit 1
fi

# Refuse to ship a boot script that lost the Wi-Fi fix or the Droprcam hook.
for needle in \
    "wpa_supplicant_wrapper" \
    "set power_save off" \
    "wpa_cli -i wlan0" \
    "sleep 3600" \
    "/root/droprcam"
do
    if ! grep -q "$needle" "$IE_SRC"; then
        echo "[-] Error: $IE_SRC is missing '$needle'."
        echo "    This camera needs the patched Dropcam-Rooter boot script, unchanged except for the background Droprcam loop."
        exit 1
    fi
done

read -p "Enter your camera's IP address (e.g. 192.168.1.100): " CAM_IP

if [ -z "$CAM_IP" ]; then
    echo "[-] Error: No camera IP address given."
    exit 1
fi

# Get the host's IP address (used for the python HTTP server)
"$ROOT_DIR/network/setup-host-usb0.sh" --auto
route=$(ip -4 -o route get to "$CAM_IP")
if [[ $CAM_IP == 192.168.75.2 && ! $route =~ [[:space:]]dev[[:space:]]usb0[[:space:]].*src[[:space:]]192\.168\.75\.1([[:space:]]|$) ]]; then
    echo "USB deployment needs a route to $CAM_IP via usb0 from 192.168.75.1. Check the USB cable and camera gadget." >&2
    exit 1
fi
HOST_IP=$(sed -n 's/.*src \([0-9.]\+\).*/\1/p' <<< "$route")

if [ -z "$HOST_IP" ]; then
    echo "[-] Error: Could not determine host IP address."
    exit 1
fi

SERVE_DIR=$(mktemp -d)
REMOTE_LOG=$(mktemp)
FIFO=$(mktemp -u)
mkfifo "$FIFO"
HTTP_PID=""
TELNET_PID=""

cleanup() {
    exec 3>&- 2>/dev/null || true
    if [ -n "$TELNET_PID" ]; then
        kill "$TELNET_PID" 2>/dev/null || true
    fi
    if [ -n "$HTTP_PID" ]; then
        kill "$HTTP_PID" 2>/dev/null || true
    fi
    rm -f "$FIFO" "$REMOTE_LOG"
    rm -rf "$SERVE_DIR"
}
trap cleanup EXIT

cp "droprcam" "$SERVE_DIR/droprcam"
"$ROOT_DIR/network/prepare-boot-hook.sh" "$IE_SRC" > "$SERVE_DIR/ie_auto.sh"
sh -n "$SERVE_DIR/ie_auto.sh"
boot_sha=$(sha256sum "$SERVE_DIR/ie_auto.sh" | cut -d ' ' -f1)
python3 "$ROOT_DIR/logging/configure-servers.py" --use-saved > "$SERVE_DIR/droprcam-servers.conf"
settings_sha=$(sha256sum "$SERVE_DIR/droprcam-servers.conf" | cut -d ' ' -f1)
cp "$ROOT_DIR/logging/configure-camera-syslog.sh" "$SERVE_DIR/configure-camera-syslog.sh"
syslog_sha=$(sha256sum "$SERVE_DIR/configure-camera-syslog.sh" | cut -d ' ' -f1)
cat "$SERVE_DIR/droprcam-servers.conf"
cp "$ROOT_DIR/logging/S99dropcam-time" "$SERVE_DIR/S99dropcam-time"
sh -n "$SERVE_DIR/S99dropcam-time"
time_sha=$(sha256sum "$SERVE_DIR/S99dropcam-time" | cut -d ' ' -f1)

echo "[+] Starting temporary HTTP server on $HOST_IP:8000..."
python3 -m http.server 8000 --bind "$HOST_IP" --directory "$SERVE_DIR" > /dev/null 2>&1 &
HTTP_PID=$!

sleep 0.3
if ! curl -sf -o /dev/null --max-time 3 "http://$HOST_IP:8000/droprcam"; then
    echo "[-] Error: HTTP server is not serving the droprcam binary."
    exit 1
fi
if ! curl -sf -o /dev/null --max-time 3 "http://$HOST_IP:8000/ie_auto.sh"; then
    echo "[-] Error: HTTP server is not serving ie_auto.sh."
    exit 1
fi

echo "[+] Connecting to camera at $CAM_IP via telnet..."
echo "[+] Transferring the daemon, boot hook, and NTP service. Please wait..."

# GNU telnet closes the session as soon as stdin hits EOF, and this camera's
# telnetd then tears the shell down before it runs the line. Hold the fifo
# open until the camera reboots.
stdbuf -oL telnet "$CAM_IP" <"$FIFO" | stdbuf -oL tee "$REMOTE_LOG" &
TELNET_PID=$!
exec 3>"$FIFO"

prompt_ready=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if grep -q '/ #' "$REMOTE_LOG" 2>/dev/null; then
        prompt_ready=1
        break
    fi
    if ! kill -0 "$TELNET_PID" 2>/dev/null; then
        break
    fi
    sleep 0.25
done

if [ "$prompt_ready" -ne 1 ]; then
    echo "[-] Error: Camera shell prompt did not appear."
    exit 1
fi

# Marker must be the whole remote output line. The shell also echoes the
# command, and that longer line must not count as success. Carriage returns
# come from the telnet pty.
wait_for_exact() {
    marker="$1"
    tries="$2"
    i=0
    while [ "$i" -lt "$tries" ]; do
        if tr -d '\r' < "$REMOTE_LOG" | grep -qx "$marker"; then
            return 0
        fi
        if ! kill -0 "$TELNET_PID" 2>/dev/null; then
            return 1
        fi
        i=$((i + 1))
        sleep 1
    done
    return 1
}

run_remote() {
    marker="$1"
    tries="$2"
    command="$3"
    printf '%s\n' "$command && echo $marker" >&3
    if ! wait_for_exact "$marker" "$tries"; then
        echo "[-] Error: Camera did not confirm '$marker'."
        echo "    Last telnet output:"
        tr -d '\r' < "$REMOTE_LOG" | tail -n 40
        exit 1
    fi
}

run_remote "WGET_BIN_OK" 120 \
    "wget -O /tmp/droprcam http://$HOST_IP:8000/droprcam"

run_remote "WGET_BOOT_OK" 30 \
    "wget -O /tmp/ie_auto.sh http://$HOST_IP:8000/ie_auto.sh"

# Check the downloaded boot script before replacing the live one.
run_remote "BOOT_SCRIPT_OK" 15 \
    "echo '$boot_sha  /tmp/ie_auto.sh' | sha256sum -c -"

# Stage in the destination directory so replacing an existing time service is atomic.
run_remote "SETTINGS_INSTALLED_OK" 30 \
    "wget -O /etc/.droprcam-servers.new http://$HOST_IP:8000/droprcam-servers.conf && echo '$settings_sha  /etc/.droprcam-servers.new' | sha256sum -c - && chmod 644 /etc/.droprcam-servers.new && mv -f /etc/.droprcam-servers.new /etc/droprcam-servers.conf"

run_remote "SYSLOG_CONFIGURED_OK" 30 \
    "wget -O /tmp/configure-camera-syslog.sh http://$HOST_IP:8000/configure-camera-syslog.sh && echo '$syslog_sha  /tmp/configure-camera-syslog.sh' | sha256sum -c - && sh /tmp/configure-camera-syslog.sh"

run_remote "TIME_INSTALLED_OK" 30 \
    "wget -O /etc/init.d/.dropcam-time.new http://$HOST_IP:8000/S99dropcam-time && echo '$time_sha  /etc/init.d/.dropcam-time.new' | sha256sum -c - && chmod 755 /etc/init.d/.dropcam-time.new && mv -f /etc/init.d/.dropcam-time.new /etc/init.d/S99dropcam-time"

run_remote "BIN_INSTALLED_OK" 15 \
    "chmod +x /tmp/droprcam && mv /tmp/droprcam /root/droprcam"

run_remote "BOOT_INSTALLED_OK" 15 \
    "if [ ! -f /mnt/dropcam/ie_auto.sh.pre-droprcam ]; then cp /mnt/dropcam/ie_auto.sh /mnt/dropcam/ie_auto.sh.pre-droprcam; fi && mv /tmp/ie_auto.sh /mnt/dropcam/ie_auto.sh && chmod +x /mnt/dropcam/ie_auto.sh"

run_remote "DROPRCAM_INSTALL_OK" 20 \
    "sync"

# Plain `reboot` is BusyBox and segfaults on this firmware, so the camera
# stays up and Droprcam never starts. `reboot -f` uses the reboot syscall.
printf '%s\n' "reboot -f" >&3

echo "[+] Waiting for camera to reboot and start Droprcam..."
rebooted=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    # A forced reboot can leave the host's old telnet TCP session half-open.
    # Check whether a new connection to telnetd still succeeds.
    if ! timeout 1 bash -c 'exec 3<>/dev/tcp/"$1"/23' _ "$CAM_IP" 2>/dev/null; then
        rebooted=1
        break
    fi
    sleep 1
done

if [ "$rebooted" -ne 1 ]; then
    echo "[-] Error: reboot -f did not reset the camera."
    echo "    The binary and boot script are installed, but Droprcam starts on boot."
    exit 1
fi

sleep 15

ready=0
for _ in $(seq 1 40); do
    if curl -s --max-time 2 "http://$CAM_IP:8080/" > /dev/null 2>&1; then
        ready=1
        break
    fi
    echo "  ... waiting for $CAM_IP:8080"
    sleep 3
done

if [ "$ready" -ne 1 ]; then
    echo "[-] Error: Droprcam did not open $CAM_IP:8080 after reboot."
    echo "    The binary is at /root/droprcam and the previous boot script was saved as /mnt/dropcam/ie_auto.sh.pre-droprcam."
    exit 1
fi

echo ""
echo "[✓] Installation script finished!"
echo "[✓] Droprcam is successfully running and the API is reachable!"
