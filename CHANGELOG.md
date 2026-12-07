# Changelog

## Unreleased

### Added

- Dropcam Pro v3 support for 1920×1080 H.264 on `/stream1`, with one encoder connection shared across viewers.
- Configurable NTP and syslog endpoints, with direct USB management and log forwarding.
- An FFmpeg soak monitor, a two-viewer Pro v3 smoke test, and automated regression tests for streaming, installation, and recovery access. See the [test guide](wiki/HOWTO.md#regression-tests).

### Changed

- SSH on port 22 uses Dropbear 2026.94, a persistent per-camera Ed25519 host key, and public-key authentication. Existing operator keys are preserved on reinstall.
- The passwordless Telnet recovery shell accepts connections only on `usb0` at `192.168.75.2:23`. Use SSH for Wi-Fi management.

### Fixed

- Corrected the backward RTSP timestamp jump when the Pro v3 encoder clock crosses a 30-bit boundary.
- Kept the Pro v3 audio hardware at 48 kHz so microphone and intercom use preserve video capture speed.
