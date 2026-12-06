# Droprcam

Droprcam turns a rooted legacy Dropcam into a local IP camera. It serves H.264 video at `rtsp://<camera-ip>/stream1` and provides microphone audio, speaker playback, night vision, and LED controls over HTTP on port 8080. The boot hook starts Droprcam in place of the Nest cloud client.

| Camera profile | Sensor and codec | Video |
|---|---|---|
| Dropcam Pro, hardware version 3 | AR0330 and WM8974 | 1920×1080 at about 14.5 fps, 1 Mbit/s constant bitrate. Droprcam shares the firmware encoder output across RTSP viewers. |
| Dropcam HD, hardware versions 1 and 2 | OV9710 and AK4642 | 1280×720 using the stock RTSP server. |

Check `cat /mnt/dropcam/hwver` on the camera to identify the board. The Pro v3 profile has been tested with simultaneous USB and Wi-Fi viewers. Use RTSP over TCP for Wi-Fi playback.

## Build and install

Use a Linux amd64 or arm64 host, a camera with working Telnet access, and the patched boot hook in the sibling checkout at `../Dropcam-Rooter/ie_auto.sh`. From the Droprcam repository root, run:

```sh
./setup.sh
./install_to_camera.sh
```

Setup downloads Go 1.20.14 if needed and cross-compiles for the Ambarella A5s running Linux 2.6.38 with `GOARCH=arm GOARM=5`. It prompts for the NTP server and UDP syslog receiver and remembers your choices. The defaults for this rig are `192.168.1.22` and `192.168.75.1:1514`. For compilation alone, run `./setup.sh --build-only`.

The installer asks for the camera's Wi-Fi or USB address, deploys the daemon and boot configuration, and reboots the camera. The direct USB link uses `192.168.75.1/24` on the host and `192.168.75.2/24` on the camera. Setup provisions the host profile on systems running NetworkManager. See the [installation and verification guide](wiki/HOWTO.md).

## Use the camera

For playback over this rig's direct USB link, run:

```sh
ffplay -rtsp_transport tcp rtsp://192.168.75.2/stream1
```

For LAN playback, substitute the camera's Wi-Fi address. Microphone and intercom audio use separate HTTP endpoints. On Pro v3, the hardware stays at 48 kHz while ALSA converts the HTTP audio to 16 kHz mono. See the [HTTP API](wiki/api.md), [audio guide](wiki/audio.md), and [GPIO reference](wiki/gpios.md).

For Home Assistant, see the [Droprcam integration](https://github.com/weegeeday/Droprcam-HACS). For build settings, logging, and stream regression checks, see the [project notes](AGENTS.md).
