# How To Install Droprcam (with dropcam-rooter)

This guide assumes your camera has already been successfully rooted using the `dropcam-rooter` exploit, meaning you have telnet access and the `ie_auto.sh` script is running on boot to keep the camera alive on your Wi-Fi network.

By default, `dropcam-rooter` bind-mounts a dummy script over the stock Nest `connect` binary so the Nest client cannot start. The patched `ie_auto.sh` also wraps `wpa_supplicant` and keeps `wlan0` up. Droprcam starts from its own background loop at the end of that file. Leave the Wi-Fi blocks and the dummy `connect` block alone.

## Automated Installation (Recommended)

We have provided a fully automated network installer that handles transferring the binary and patching the boot sequence for you.

1. On your host PC, navigate to the `Droprcam` directory.
2. Ensure you have built the binary first by running `./setup.sh`.
3. Run the installation script:
   ```bash
   ./install_to_camera.sh
   ```
4. Enter your camera's IP address when prompted.

The script will automatically:
* Spin up a temporary local HTTP server.
* Connect to your camera via Telnet and keep that session open until the transfer finishes.
* Download the compiled `droprcam` binary into the persistent `/root/` directory.
* Install the patched `Dropcam-Rooter/ie_auto.sh`. That file still has the `wpa_supplicant` `-W` wrapper, the dummy `connect` bind-mount, and the `wlan0` watchdog. It starts `/root/droprcam` in a separate background loop.
* Save the previous boot script as `/mnt/dropcam/ie_auto.sh.pre-droprcam` the first time.
* Reboot the camera.

## Manual Installation

If you prefer to install it manually:

1. **Host PC:** Serve the binary and the patched boot script:
   ```bash
   cp ../Dropcam-Rooter/ie_auto.sh .
   python3 -m http.server 8000
   ```

2. **Camera:** Telnet in, download the binary, and make it executable:
   ```bash
   wget http://<YOUR_PC_IP>:8000/droprcam -O /root/droprcam
   chmod +x /root/droprcam
   ```

3. **Camera:** Install the patched `Dropcam-Rooter/ie_auto.sh` over `/mnt/dropcam/ie_auto.sh`. Leave the `wpa_supplicant` wrapper, the `sleep 3600` dummy `connect` block, and the `wlan0` watchdog loop in place. The Droprcam loop at the end of that file is already backgrounded, so `bootstrap.sh` can still bring Wi-Fi up:
   ```bash
   wget http://<YOUR_PC_IP>:8000/ie_auto.sh -O /mnt/dropcam/ie_auto.sh
   chmod +x /mnt/dropcam/ie_auto.sh
   ```
   Serve `../Dropcam-Rooter/ie_auto.sh` from the HTTP server in step 1. Do not replace the dummy `connect` script with Droprcam. That bind-mount is what keeps the stock Nest client from starting and fighting the Wi-Fi setup.

4. **Camera:** Save, flush, and reboot!
   ```bash
   sync
   reboot
   ```

## Verification
Once the camera reboots, you should immediately hear the camera's mechanical click (IR filter resetting) and see the blue status LED turn on. You are now ready to stream video via `rtsp://<camera_ip>/stream1` and control the hardware via the [HTTP API](api.md)!
