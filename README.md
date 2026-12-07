# Droprcam

[![CI](https://github.com/lispmeister/Droprcam/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/lispmeister/Droprcam/actions/workflows/tests.yml)
[![Latest release](https://img.shields.io/github/v/release/lispmeister/Droprcam)](https://github.com/lispmeister/Droprcam/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Go 1.20.14](https://img.shields.io/badge/Go-1.20.14-00ADD8?logo=go&logoColor=white)](setup.sh)
[![Changelog](https://img.shields.io/badge/changelog-Keep%20a%20Changelog-orange)](CHANGELOG.md)

Droprcam turns a rooted legacy Dropcam into a local IP camera. It serves H.264 video at `rtsp://<camera-ip>/stream1` and provides microphone audio, speaker playback, night vision, and LED controls over HTTP on port 8080. The boot hook starts Droprcam in place of the Nest cloud client.

| Camera profile | Sensor and codec | Video |
|---|---|---|
| Dropcam Pro, hardware version 3 | AR0330 and WM8974 | 1920×1080 at about 14.5 fps, 1 Mbit/s constant bitrate. Droprcam shares the firmware encoder output across RTSP viewers. |
| Dropcam HD, hardware versions 1 and 2 | OV9710 and AK4642 | 1280×720 using the stock RTSP server. |

Check `cat /mnt/dropcam/hwver` on the camera to identify the board. The Pro v3 profile has been tested with simultaneous USB and Wi-Fi viewers. Use RTSP over TCP for Wi-Fi playback.

## Build and install

Use a Linux amd64 or arm64 host, a camera with working Telnet access, and the patched boot hook in the sibling checkout at `../Dropcam-Rooter/ie_auto.sh`. Install the ARM soft-float cross compiler and build tools (on Debian, `sudo apt install build-essential gcc-arm-linux-gnueabi curl bzip2 openssh-client`). Have an SSH public key and its matching private key or agent available. From the repository root, run

```sh
./setup.sh
./install_to_camera.sh
```

Setup downloads Go 1.20.14 if needed and cross-compiles for the Ambarella A5s running Linux 2.6.38 with `GOARCH=arm GOARM=5`. It prompts for the NTP server and UDP syslog receiver and remembers your choices. The defaults for this rig are `192.168.1.22` and `192.168.75.1:1514`. Setup also fetches and verifies pinned Dropbear 2026.94 and musl 1.2.6 sources and builds a static SSH server for the original kernel. For compilation alone, run `./setup.sh --build-only`.

The installer uses USB Telnet at `192.168.75.2` by default, deploys the daemon and boot configuration, and reboots the camera. Use USB for repeat installations. An older boot hook that still exposes Telnet on Wi-Fi can use the LAN for the initial upgrade. The direct USB link uses `192.168.75.1/24` on the host and `192.168.75.2/24` on the camera. Setup provisions the host profile on systems running NetworkManager. Log in with `ssh root@192.168.75.2` over USB or use the camera’s Wi-Fi address. Port 22 uses a per-camera Ed25519 host key and public-key login. The installer prints the fingerprint. See the [installation and verification guide](wiki/HOWTO.md).

## Root access

### Set the root password over USB Telnet

Connect the camera by USB and run `telnet 192.168.75.2` on the host. The camera accepts port 23 only on its `usb0` interface. Wi-Fi clients use `ssh root@<camera-wifi-ip>` on port 22. At the USB Telnet shell, run

```sh
passwd root
```

Enter the new password twice when prompted. USB Telnet carries cleartext and opens a root shell directly, including after you set a password. Keep the USB link private. Wi-Fi SSH requires an authorized key.

### Authorize an SSH key for root

The installer creates `/root/.ssh` and touches `/root/.ssh/authorized_keys`, sets root ownership and modes `0700` and `0600` respectively, and preserves existing keys. It adds the host's `~/.ssh/id_ed25519.pub` by default, falling back to `~/.ssh/id_rsa.pub`. To select a different key during installation, run `DROPRCAM_SSH_PUBKEY=/path/to/operator.pub ./install_to_camera.sh`.

To add another operator manually, run `cat ~/.ssh/id_ed25519.pub` on **that operator's host** and copy the entire public-key line. In the **camera's USB Telnet shell**, run

```sh
umask 077
mkdir -p /root/.ssh
touch /root/.ssh/authorized_keys
chown 0:0 /root/.ssh /root/.ssh/authorized_keys
chmod 700 /root/.ssh
chmod 600 /root/.ssh/authorized_keys
cat >> /root/.ssh/authorized_keys
```

Press Enter to start a fresh line, paste the public key on one line, press Enter, then press Ctrl-D to finish. Keep the Telnet shell open and test from the operator's host in a second terminal. On first login, compare the camera's host fingerprint with the one printed by the installer.

```sh
ssh -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 root@192.168.75.2 'id -u'
```

A successful root login prints `0`. The new key takes effect immediately.

## Use the camera

For playback over this rig's direct USB link, run:

```sh
ffplay -rtsp_transport tcp rtsp://192.168.75.2/stream1
```

For LAN playback, substitute the camera's Wi-Fi address. Microphone and intercom audio use separate HTTP endpoints. On Pro v3, the hardware stays at 48 kHz while ALSA converts the HTTP audio to 16 kHz mono. See the [HTTP API](wiki/api.md), [audio guide](wiki/audio.md), and [GPIO reference](wiki/gpios.md).

For Home Assistant, see the [Droprcam integration](https://github.com/weegeeday/Droprcam-HACS). For build settings, logging, and stream regression checks, see the [project notes](AGENTS.md).
