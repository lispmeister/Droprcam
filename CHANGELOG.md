# Changelog

## v0.2.0 (2026-12-18)

This release restores the HD initialization sequence, isolates stalled Pro v3 viewers and adds installation and recovery checks for both profiles. The camera continues to use its existing Linux kernel.

### Upgrading

- **HD** keeps the firmware RTSP server and default audio device. The HD build skips Pro tooling. The installer preserves the current hook, checks for a real HD startup loop and adds one only when missing. It rejects ambiguous hooks and checks the binary size before replacement.
- **Pro v3** uses the [compatible Rooter hook](https://github.com/lispmeister/Dropcam-Rooter/blob/7814ca4d1ea9ea0a68e8f2a9ca71e29d9101cc81/ie_auto.sh). The installer stages and verifies files, preserves SSH authorizations and rolls back handled failures. Host network provisioning requires an explicit USB interface. Existing working routes are preserved and checked again after reboot.
- A failed hardware read stops installation and daemon startup. Only hardware version 3 selects Pro. Both profiles verify a changed Linux boot ID through `/health` after reboot.

### Playback, controls and diagnostics

- Pro v3 isolates failed TCP viewers and reports per-session queue drops. It coordinates UDP setup for clients sharing an address, refreshes H.264 parameters at keyframes and detects stalled timestamps or listener failures.
- Both profiles serialize control requests, report write failures and finish active IR pulses before shutdown. Pro restores acknowledged settings across daemon restarts within the same boot. White remains available on HD only.
- Pro keeps a 4 KiB local log of errors and higher priorities while forwarding all priorities to the configured receiver. The soak monitor flags invalid media timestamps.

### Verification and limits

Tests cover timestamp rollover, concurrent viewers, control failures, installer rollback and isolated networking. Earlier builds were tested on a Pro v3. A Wi-Fi run ended during a host USB over-current event, with the cause unconfirmed. The latest changes have been tested in isolation. Physical HD validation is outstanding. Rollback cannot guarantee recovery after power loss.

## v0.1.0 (2026-12-07)

First release of the fork, based on `weegeeday/Droprcam` at commit `8554eb5`. [Full comparison with the fork point](https://github.com/lispmeister/Droprcam/compare/8554eb50acf92164862da34c5bcd588ec3961848...v0.1.0)

### Camera and streaming

- Droprcam reads `/mnt/dropcam/hwver` at startup. The Pro v3 profile selects the AR0330 sensor, WM8974 mixer, and board-specific pins for the status LEDs and IR-cut filter. HD v1 and v2 retain their OV9710 sensor, AK4642 mixer, and stock 720p RTSP server. [GPIO reference](wiki/gpios.md)
- Pro v3 serves native 1920×1080 H.264 at `/stream1` over RTSP/TCP or UDP. One connection to the firmware encoder at `127.0.0.1:2000` supplies all viewers. The sensor runs at 29.97 fps and the encoder delivers about 14.5 fps at 1 Mbit/s to support simultaneous USB and Wi-Fi playback.
- The Pro publisher waits for H.264 parameter sets and a keyframe before advertising the stream. If the encoder disconnects or supplies no playable picture for ten seconds, the daemon exits so the boot supervisor can restart it. Startup clears leftover media workers and reuses the initialized sensor and DSP across daemon restarts. Repeated RTSP write errors are counted and logged at most once every five seconds.
- Fixed the large backward playback-time jump seen during long captures. The Pro publisher extends the firmware’s 90 kHz timestamps across each 30-bit boundary (about 3 h 19 min), preserving frame reordering and normal 32-bit RTP wraparound.
- Fixed a Pro v3 slowdown when using the microphone or intercom. The WM8974 now stays at 48 kHz while ALSA converts to the HTTP format of 16 kHz, mono, signed 16-bit PCM. Playback and capture processes follow the lifetime of the HTTP request. [Audio guide](wiki/audio.md)

### Build and installation

- `setup.sh` selects Go 1.20.14 for Linux amd64 or arm64 build hosts and cross-compiles for the camera’s ARM soft-float target (`GOARM=5`) on Linux 2.6.38. It also builds the static SSH server and USB recovery listener from checksum-pinned Dropbear 2026.94 and musl 1.2.6 sources. Use `--build-only` to skip host network setup and server prompts.
- The installer now deploys the patched `ie_auto.sh` from the sibling Dropcam-Rooter checkout alongside the daemon. It checks the hook for Wi-Fi recovery and daemon startup, keeps the provisioning shell open until commands finish, and verifies the boot and service files before installing them.
- Repeat installs default to USB. An older camera with Wi-Fi Telnet can use the LAN for the initial upgrade. The installer uses BusyBox `reboot -f` to work around a crash in plain `reboot`, then verifies HTTP on port 8080, root SSH login, and the sole USB Telnet listener. [Installation guide](wiki/HOWTO.md)

### Networking, time, and logs

- Setup and installation provision the host’s persistent NetworkManager profile `dropcam-usb0` at `192.168.75.1/24`, with no default gateway. The camera boot hook brings up USB Ethernet at `192.168.75.2/24` and recovers it after USB gadget changes. Wi-Fi remains available for LAN playback.
- Setup prompts for the NTP peer and UDP syslog receiver, saves the choices for repeat installs, and deploys them to `/etc/droprcam-servers.conf`. The rig defaults are `192.168.1.22` for time and `192.168.75.1:1514` for logs.
- The camera starts BusyBox `ntpd` during boot and writes synchronized UTC to the hardware clock so the next boot starts with a usable time.
- Kernel, daemon, and native media logs are available in the camera’s RAM log and forwarded to the configured receiver. The optional systemd receiver on the USB host accepts the camera’s datagrams, publishes them under the journal tag `dropcam`, and timestamps the rotating archive at `/var/log/dropcam/camera.log` in UTC. It retains four backups of about 8 MiB each. [USB syslog guide](wiki/HOWTO.md#receive-syslog-over-usb)

### Remote access

- SSH on port 22 uses Dropbear 2026.94 with a persistent Ed25519 host key generated on each camera. Root login requires a public key, and TCP forwarding is disabled. The installer prints the host fingerprint, verifies login against that key after reboot, then replaces the legacy SSH executables.
- The installer accepts Ed25519 operator keys or RSA keys of at least 2048 bits. It preserves existing authorizations and key restrictions on reinstall and enforces root ownership and modes `0700` on `/root/.ssh` and `0600` on `authorized_keys`. [Root access instructions](README.md#root-access)
- Passwordless recovery Telnet binds exclusively to the camera’s `usb0` device at `192.168.75.2:23`. The listener recovers when the gadget is recreated. Wi-Fi management uses SSH.

### Testing and documentation

- Added an FFmpeg soak monitor that records decoded frames, elapsed media time, warnings, timestamp jumps, reconnects, and USB camera logs. On interruption it checks reachability over Wi-Fi and USB. Early exits, stalls, and timestamp jumps count against the verdict even if playback resumes. Missing USB log coverage can make a run inconclusive. [Soak test guide](wiki/HOWTO.md#eight-hour-wi-fi-stability-test)
- Added a Pro v3 hardware smoke test that decodes simultaneous USB and Wi-Fi streams while exercising both microphone and intercom. It checks frame progress and verifies that the camera and daemon stayed up. [Regression and hardware tests](wiki/HOWTO.md#regression-tests)
- Added Go regression tests for encoder framing, timestamp rollover, multiple RTSP viewers, and encoder failure and recovery. Python tests cover boot-hook preparation and monitoring verdicts. Isolated Linux tests exercise SSH provisioning, key preservation, and USB-only Telnet binding and recovery. GitHub Actions runs the host suites, the Go race detector, and an ARM soft-float cross-build on pushes to `main` and on pull requests. [CI workflow](.github/workflows/tests.yml)
- Updated the README and wiki with board profiles, build and installation steps, SSH keys and root passwords, HTTP controls, audio formats, GPIO assignments, and verification procedures. Added project notes for the camera rig and README badges for CI, releases, license, Go, and the changelog. [Project notes](AGENTS.md) · [HTTP API](wiki/api.md)
