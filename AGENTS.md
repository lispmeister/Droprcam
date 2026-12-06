# Working on Droprcam

## Project goals

Keep legacy Dropcams usable as local IP cameras without the Nest cloud. The immediate goal is reliable H.264 video at `rtsp://<camera-ip>/stream1` on the **Dropcam Pro hardware version 3**. Preserve the HTTP audio and hardware controls on port 8080 and the separate Dropcam HD profiles. Check `/mnt/dropcam/hwver` before changing sensor or GPIO settings. The Pro v3 uses the AR0330 sensor and WM8974 audio codec.

The last verified deployment runs the logging-enabled daemon with the stock RTSP server. A Pro v3 replacement in `stream.go` that reads frames from the firmware's `tcp_stream_server` has been cross-compiled locally. Playback on the camera is still unverified. Check the running processes and logs before assuming the worktree matches the installed binary.

## Build and deployment

Run `./setup.sh` from the repository root on Linux amd64 or arm64. It downloads **Go 1.20.14** into `.go1.20/` if needed, runs `go mod tidy`, and writes `./droprcam`. The Ambarella A5s runs Linux 2.6.38. Keep the camera target at `GOOS=linux GOARCH=arm GOARM=5` for software floating point, even when the build host is arm64.

To rebuild with the pinned toolchain already installed:

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=5 ./.go1.20/bin/go build -ldflags="-s -w" -o droprcam .
```

`./install_to_camera.sh` is a deployment operation. It installs the binary at `/root/droprcam`, installs the boot hook from the sibling checkout `../Dropcam-Rooter/ie_auto.sh` at `/mnt/dropcam/ie_auto.sh`, and reboots the camera. Preserve the hook's Wi-Fi recovery, watchdog, and daemon restart loop. Its post-install check reaches port 8080 only. Verify video separately. See [the installation guide](wiki/HOWTO.md) and [the HTTP API](wiki/api.md).

## Network on this rig

| Connection | Server | Camera | Use |
|---|---|---|---|
| Wi-Fi (`wlan0`) | `192.168.1.78` at last check | `192.168.1.58` at last check | Normal LAN playback. Addresses are DHCP-assigned. |
| USB Ethernet (`usb0`) | `192.168.75.1/24` | `192.168.75.2/24` | Direct management, isolated video checks, and syslog forwarding. |

The server's persistent NetworkManager profile is `dropcam-usb0`, with no default gateway. Before attributing a dropout to the camera, run `ip route get 192.168.75.2` on the server. Expect `dev usb0 src 192.168.75.1`. A `169.254.x.x` address alone leaves the camera subnet unreachable over USB. Open the camera shell with `telnet 192.168.75.2`.

The stock server has closed TCP streams at about 65 seconds while the camera remained reachable over USB. When validating a fix, decode beyond that interval, check that the frame count advances, and look for decoder errors or early EOF. Compare TCP and UDP over USB first, then repeat on Wi-Fi. Record any concurrent viewers. For example, run this on the server:

```sh
timeout 160 ffmpeg -nostdin -hide_banner -stats -rtsp_transport tcp \
  -i rtsp://192.168.75.2/stream1 -map 0:v:0 -an -t 120 -f null -
```

Check that FFmpeg reaches two minutes of **video time**. It can exit successfully after an early EOF.

## Logs

On the camera, `/usr/bin/bootstrap.sh` starts BusyBox `syslogd -C128 -S -R 192.168.75.1:1514 -L` and `klogd`. This keeps a local RAM buffer (`logread -f`) and forwards messages over USB. `camera_log.go` routes daemon and native media output through `logger`. Look for `kernel`, `droprcam`, and `dropcam-media` inside the received messages.

On the server, `dropcam-syslog.socket` listens on UDP `192.168.75.1:1514` and activates `dropcam-syslog.service`. The [receiver and systemd units](logging/) accept records from `192.168.75.2`. Use either view:

```sh
journalctl -f -t dropcam               # Live server journal
sudo tail -F /var/log/dropcam/camera.log  # Persistent archive, follows rotation
```

The server journal is volatile. The archive retains one active file and four backups of about 8 MiB each. Use the archive's leading UTC receive timestamp to correlate failures because the camera clock can report 2004. To check forwarding end to end, run `logger -t dropcam-check usb-log-test` in the camera shell and look for the marker in both server views.
