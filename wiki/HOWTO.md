# How To Install Droprcam (with dropcam-rooter)

This guide assumes your camera has already been successfully rooted using the `dropcam-rooter` exploit, meaning you have telnet access and the `ie_auto.sh` script is running on boot to keep the camera alive on your Wi-Fi network.

By default, `dropcam-rooter` bind-mounts a dummy script over the stock Nest `connect` binary so the Nest client cannot start. The patched `ie_auto.sh` also wraps `wpa_supplicant` and keeps `wlan0` up. Droprcam starts from its own background loop at the end of that file. Leave the Wi-Fi blocks and the dummy `connect` block alone.

## Automated Installation (Recommended)

We have provided a fully automated network installer that handles transferring the binary and patching the boot sequence for you.

1. On a Linux amd64 or arm64 host, open the repository root. The installer expects the patched Wi-Fi, watchdog, and daemon boot hook at `../Dropcam-Rooter/ie_auto.sh`.
2. Run `./setup.sh` to choose the camera's time server and log server, prepare USB Ethernet, and build the daemon. Enter an IPv4 address or DNS hostname for NTP. For UDP syslog, enter a host with an optional port. A bare host uses port 514. Press Enter to accept the displayed values. The first-run defaults on this rig are `192.168.1.22` and `192.168.75.1:1514`. For compilation alone, use `./setup.sh --build-only`.
3. Run the installation script:
   ```bash
   ./install_to_camera.sh
   ```
4. Enter `192.168.75.2` for direct USB installation, or the camera's Wi-Fi address for LAN installation. If the camera still presents itself as a USB setup disk, use Wi-Fi for the first install.

On NetworkManager hosts, setup and installation create or update the persistent `dropcam-usb0` Ethernet profile. It autoconnects on `usb0` with `192.168.75.1/24` and no default gateway. You can run setup before plugging in the camera. The helper uses `sudo nmcli` when it needs to change or activate the profile. For other network managers, assign the same address to the host's USB interface before deploying over USB.

Setup saves your answers in the checkout's ignored `.droprcam-servers.json`. The installer reuses them, or prompts if you skipped setup. To change destinations, rerun setup and install again. The chosen log server must already accept UDP syslog on the selected port.

The installer performs these steps.

* Spin up a temporary local HTTP server.
* Connect to your camera via Telnet and keep that session open until the transfer finishes.
* Download the compiled `droprcam` binary into the persistent `/root/` directory.
* Install the patched `Dropcam-Rooter/ie_auto.sh`. That file still has the `wpa_supplicant` `-W` wrapper, the dummy `connect` bind-mount, and the `wlan0` watchdog. It starts `/root/droprcam` in a separate background loop.
* Include the camera USB boot setup. It brings up the Ethernet gadget at `192.168.75.2/24` and retries during the first minute while the firmware initializes its USB setup disk.
* Save the previous boot script as `/mnt/dropcam/ie_auto.sh.pre-droprcam` the first time.
* Install the selected endpoints in `/etc/droprcam-servers.conf`. BusyBox NTP synchronizes UTC and updates the hardware clock. The firmware's syslog startup forwards to the selected receiver and keeps the local RAM log.
* Reboot the camera.

## Manual Installation

If you prefer to install it manually:

1. **Host PC:** Serve the binary and the patched boot script:
   ```bash
   network/prepare-boot-hook.sh ../Dropcam-Rooter/ie_auto.sh > ie_auto.sh
   python3 logging/configure-servers.py --use-saved > droprcam-servers.conf
   python3 -m http.server 8000
   ```

2. **Camera:** Telnet in, download the binary, and make it executable:
   ```bash
   host_ip=192.168.75.1  # Use the host LAN address when installing over Wi-Fi.
   wget -O /root/.droprcam.new "http://$host_ip:8000/droprcam" &&
     chmod 755 /root/.droprcam.new && mv /root/.droprcam.new /root/droprcam
   ```

3. **Camera:** Install the patched `Dropcam-Rooter/ie_auto.sh` over `/mnt/dropcam/ie_auto.sh`. Leave the `wpa_supplicant` wrapper, the `sleep 3600` dummy `connect` block, and the `wlan0` watchdog loop in place. The Droprcam loop at the end of that file is already backgrounded, so `bootstrap.sh` can still bring Wi-Fi up:
   ```bash
   wget -O /mnt/dropcam/.ie_auto.new "http://$host_ip:8000/ie_auto.sh" &&
     chmod 755 /mnt/dropcam/.ie_auto.new &&
     { test -f /mnt/dropcam/ie_auto.sh.pre-droprcam || cp /mnt/dropcam/ie_auto.sh /mnt/dropcam/ie_auto.sh.pre-droprcam; } &&
     mv /mnt/dropcam/.ie_auto.new /mnt/dropcam/ie_auto.sh
   ```
   Serve the prepared copy from step 1. The dummy `connect` bind-mount keeps the stock Nest client from starting and fighting the Wi-Fi setup.

4. Install the server settings, update syslog startup, and install the time service from the same HTTP server, then flush and reboot the camera.
   ```bash
   wget -O /etc/.droprcam-servers.new "http://$host_ip:8000/droprcam-servers.conf" &&
     mv /etc/.droprcam-servers.new /etc/droprcam-servers.conf &&
     wget -O /tmp/configure-camera-syslog.sh "http://$host_ip:8000/logging/configure-camera-syslog.sh" &&
     sh /tmp/configure-camera-syslog.sh &&
     wget -O /etc/init.d/.dropcam-time.new "http://$host_ip:8000/logging/S99dropcam-time" &&
     chmod 755 /etc/init.d/.dropcam-time.new &&
     mv /etc/init.d/.dropcam-time.new /etc/init.d/S99dropcam-time &&
     sync && reboot -f
   ```

## Verification

On the host, run `ip -4 route get 192.168.75.2`. Expect `dev usb0 src 192.168.75.1`. On the camera, `ip route get 192.168.75.1` should show `dev usb0 src 192.168.75.2`. This link carries direct management, video, and syslog to the host.

After Wi-Fi obtains a lease, check `pidof ntpd`, `date -u`, and `cat /proc/driver/rtc` in the camera shell. A `dropcam-time` syslog message records when the service saves synchronized time to the RTC.

The installer's post-reboot check verifies that port 8080 responds. On the host, decode two minutes of H.264 to check playback beyond the stock server's observed 65-second disconnect. For Wi-Fi, substitute the camera's DHCP address.

```sh
timeout 160 ffmpeg -nostdin -hide_banner -stats -rtsp_transport tcp \
  -i rtsp://192.168.75.2/stream1 -map 0:v:0 -an -t 120 -f null -
```

Look for two full minutes of **video time**, an advancing frame count, and no decode errors. An early EOF can also produce a successful exit code. The [audio guide](audio.md) explains how to check the microphone while video is running.

## Receive syslog over USB

If the host is the selected log server, the supplied systemd socket and receiver can accept UDP on `192.168.75.1:1514` from the camera at `192.168.75.2`. To install them on that host, run the following from the repository root:

```sh
sudo install -D -m 0644 logging/dropcam-syslog.py /usr/local/libexec/dropcam-syslog.py
sudo install -m 0644 logging/dropcam-syslog.{socket,service} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now dropcam-syslog.socket
```

Run `logger -t dropcam-check usb-log-test` in the camera shell. On the host, use `journalctl --utc -f -t dropcam` for live messages or `sudo tail -F /var/log/dropcam/camera.log` for the rotating archive. On the camera, `logread -f` follows the local RAM log. If you chose a different receiver during setup, check for the test message there.
