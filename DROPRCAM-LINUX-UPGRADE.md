# Upgrading Linux on the Dropcam Pro v3

Assessment as of 2026-12-06. The target is a **Dropcam Pro hardware version 3**, board name **Coconut**, with an Ambarella **A5s**. Success means this board can run a maintained kernel and still deliver the local camera functions we use today. The principal milestone is sustained, decodable 1920×1080 H.264 produced by the hardware encoder.

**The DSP firmware has been recovered. The largest remaining uncertainty is the interface between that firmware and Linux.** We have a working reference camera and a verified copy of the three firmware files. We have yet to identify a public, buildable A5s/Coconut driver stack for a maintained kernel. The most valuable first investment is **2–5 engineer-days** to collect the corresponding host-side artifacts and establish exactly which driver sources and interface definitions we can obtain. A full port with usable source is provisionally **51–134 engineer-days**, including system testing. Without that source, a completion date would be speculative.

## What runs on the camera today

| Component | Evidence from the deployed Pro v3 | Consequence for an upgrade |
|---|---|---|
| Kernel and CPU | `Linux 2.6.38.8 #21 PREEMPT`, built 2015-06-19 with GCC 4.5.2. The live config enables `CONFIG_PLAT_AMBARELLA_A5S`, `CONFIG_MACH_COCONUT`, `CONFIG_CPU_V6`, and `CONFIG_AEABI`. | This is a vendor board port on 32-bit ARMv6. Its kernel series is out of upstream maintenance. The current Go 1.20.14 build uses `GOARM=5` for software floating point. |
| Memory and userspace | Linux reports 135,832 KiB of RAM, about 133 MiB visible to the kernel. The image has BusyBox 1.19.3 and a glibc 2.13 loader. | Budget the kernel, root filesystem and capture queues against measured memory. Establish which physical ranges the DSP owns before allocating Linux memory there. |
| Flash and boot | Ambarella NAND driver, UBI volume `ubi0:rootfs` mounted as UBIFS. MTD reports 6 MiB each for `pri` and `sec`, 46 MiB each for `bak` and `lnx`, and 3 MiB for `dsp`. | Verify boot image format, kernel size limit, NAND error correction, and actual recovery behavior on a spare. Partition names alone cannot establish that the camera will fall back to a second image. |
| Video | AR0330 sensor. The stock `--ar0330` path sets `board_vin0_vsync_irq_gpio` to `-1` and loads `mt9t002.ko`. The running media stack includes `vin`, `dsp`, `imgproc`, `iav`, `/dev/ucode`, and `/dev/iav`. | Recover the actual sensor timing, electrical interface, DSP memory map and driver interfaces for this board. A generic ARMv6 kernel and a sensor driver alone cannot produce this stream. |
| Audio and board controls | WM8974 with board-specific Ambarella I²S support. At 48 kHz hardware PCM the codec clock is 12.288 MHz. Opening it at 16 kHz previously slowed native capture to about 11 fps. ALSA converts the HTTP audio to and from 16 kHz mono. | Exercise microphone and intercom while measuring video. Preserve IR-cut, illumination and LED control with the Pro v3 GPIO mapping. |
| Networking and time | Wi-Fi uses `ath6kl_sdio`. USB Ethernet uses `ambarella_udc` and `g_ether`. USB connects host `192.168.75.1` to camera `192.168.75.2`. This rig sends syslog to `192.168.75.1:1514` and syncs time from `192.168.1.22`. | Keep USB available for diagnostics when Wi-Fi fails. Preserve configurable NTP/syslog endpoints, RTC initialization and a working watchdog. |

Today the firmware's media services produce H.264. Droprcam reads complete Annex B access units and their 32-bit, 90 kHz presentation timestamps from a single connection to `tcp_stream_server` on loopback port 2000. It publishes them at `/stream1`. The reference mode is a 29.97 fps sensor, approximately 14.5 encoded fps, 1920×1080, and 1 Mbit/s CBR. These two frame rates measure different stages of the pipeline. Retain the Dropcam HD's separate profile and stock RTSP path when changing the Pro backend. [Pro hardware profile](hardware.go) · [Stream reader and RTSP publisher](stream.go) · [Rig, audio and network notes](AGENTS.md)

## Firmware inventory and recovery

The stock `/usr/local/bin/init.sh` calls `/usr/local/bin/load_ucode /lib/firmware`. The following files were copied from the running camera over USB. Their sizes and SHA-256 digests match both the extracted copies and the members of the saved archive.

| File in `/lib/firmware` | Bytes | SHA-256 |
|---|---:|---|
| `orccode.bin` | 1,678,191 | `0d5d9e25015bbd3100a374e6a157d383bae7013f8ff75d7810aaf367f20ca912` |
| `orcme.bin` | 222,068 | `700cad81907a25d30854372a13b79ef21c7db244b3324c69f0696a6b63aa835d` |
| `default_binary.bin` | 262,144 | `771cf33cd2f123dc188715d032f632d587d1771a751c54b840d6668b01bbe115` |

**Verified server location:** `/home/fix/projects/dropcam/dropcam-dsp-firmware-backup/pro-v3-dsp.YSPCiY5D/`, a sibling of this checkout. It contains `dsp-firmware.tar`, `SHA256SUMS`, and the three extracted files. On this rig, verify the extracted set from the repository root with:

```sh
(cd ../dropcam-dsp-firmware-backup/pro-v3-dsp.YSPCiY5D && sha256sum -c SHA256SUMS)
```

If a new copy is needed, archive those three named files from the camera's mounted `/lib/firmware`, transfer over USB, and verify against the table. The stock loader uses that directory. The contents and boot-time role of the NAND partition named `dsp` are still unverified. For a full recovery image, also preserve the stock NAND layout, boot images, board-specific configuration and calibration, and demonstrate restoration on a spare Pro v3.

**What still needs to be collected:** the build #21 kernel configuration from `/proc/config.gz`, the installed modules and dependency list, `load_ucode`, startup scripts, `mediaserver`, `image_server`, `encode_server`, `tcp_stream_server`, and the libraries and tuning data they open. Record versions, hashes, boot logs, clock settings, memory reservations and interrupt counts alongside a known-good capture. The existing firmware archive covers only the three files in the table.

## Upgrade options

| Option | What it delivers | Effort and decision |
|---|---|---|
| Relay from the modern USB host | One RTSP/TCP reader pulls the existing encoded feed over USB. The host serves LAN viewers without transcoding. The camera still runs 2.6.38.8. | **0.5–2 engineer-days** for setup and comparison, plus an unattended eight-hour soak. Lowest-cost way to isolate Wi-Fi and viewer load. An on-camera encoder stall will still interrupt the relay. |
| Investigate a later A5s vendor board-support package (BSP) | Another A5s product, the Kuna KNP01, reportedly ran Linux 3.8.8. Its BSP could supply register definitions, driver source or a useful comparison with build #21. That kernel series is also obsolete. | Use the **2–5 day source investigation** below. Before scheduling adaptation, check the exact chip revision, firmware command format, sensor support and source coverage. A Kuna image is for a different board. [Kuna A5s hardware report](https://github.com/HuskerMinion/kuna-local) |
| Port Coconut and its capture pipeline to Linux LTS | A maintained kernel on the original camera, with a modern capture interface and local RTSP, audio and controls. Linux 6.18.y is a candidate. Kernel.org lists it as longterm with projected support through December 2028. | **51–134 engineer-days** under the source and hardware assumptions below. Recheck the LTS horizon when implementation starts. [Kernel.org release schedules](https://www.kernel.org/category/releases.html) |

We found no public maintained image demonstrated on Coconut with hardware H.264. OpenIPC lists Ambarella S2L and S3L, and its S3L work illustrates how to test the loader and kernel interface separately from a real sensor and DSP. Neither establishes A5s command or image compatibility. Nest's source-compliance publication and the historical discussion of its Ambarella 2.6.38 tree are leads for locating the exact kernel and board sources. The availability of build #21's media driver source remains open. [OpenIPC hardware list](https://openipc.org/supported-hardware/full-list) · [OpenIPC S3L experiments](https://github.com/OpenIPC/qemu-bench/blob/master/docs/ambarella.md) · [Nest source-compliance notice](https://nest.com/downloads/legal/open_source_compliance_en.pdf) · [libcamera discussion](https://lists.libcamera.org/pipermail/libcamera-devel/attachments/20200630/fba35f16/attachment.htm)

## Driver design and first hardware proof

The ARM runs Linux while the DSP executes the recovered firmware. A modern kernel can obtain the three files through `request_firmware()`. The A5s driver must still place each image in the correct region, set up shared memory, sequence clocks and reset, start the DSP and observe a response from the running firmware. It must then configure video input and encoding, submit commands, handle interrupts, and return encoded buffers in time for the DSP to reuse them. Linux does not promise a stable in-kernel binary interface across releases. The practical paths are porting the old drivers from source or implementing the verified subset of their behavior that this camera needs. [Linux firmware API](https://docs.kernel.org/driver-api/firmware/request_firmware.html) · [Linux kernel driver interface](https://docs.kernel.org/process/stable-api-nonsense.html)

1. **Establish the ARM–DSP protocol.** For each firmware region, command, status reply, interrupt and frame descriptor, record the definition, its source, and an observation from the stock system. Include address translation, cache coherency, buffer ownership, completion ordering, timestamps, and restart behavior. A userspace trace of `/dev/iav` can reveal what the media services request. The kernel-to-DSP messages require their own evidence. If matching source implements the vendor interface, running stock media programs on the spare is a useful intermediate test.
2. **Boot a spare and obtain a DSP response.** Verify serial recovery and a restorable stock image first. Boot a small kernel and initramfs from RAM if the bootloader permits it. Describe Coconut's interrupts, timers, clocks, resets and memory in board support and device tree. Reserve the verified DSP regions before normal Linux allocations. The milestone is a repeatable firmware-generated reply after a cold start. A successful firmware file read proves only the filesystem part. [Linux DMA guidance](https://docs.kernel.org/core-api/dma-api-howto.html)
3. **Bring up one complete imaging mode.** Configure the AR0330 and video input, establish frame progress, then reproduce preview, image processing and H.264 setup from the stock profile. The reference system has counters named `vin0_idsp`, `vin0_idsp_last_pixel` and `vdsp`. Use them to distinguish sensor timing from encoder progress. Identify which exposure, gain, white balance and tuning functions the stock `image_server` supplies and preserve them for day and IR use.
4. **Expose a V4L2 capture node.** Model the AR0330 as a sensor subdevice and the sensor-fed encoder as a streaming capture node. Use `videobuf2` and `V4L2_PIX_FMT_H264`, with one complete access unit per buffer. Return sequence, keyframe flags and timestamps. Start by copying compressed data into capture buffers so a stalled consumer cannot retain DSP-owned memory. Handle slow readers, oversized frames, queue exhaustion, stop/start and DSP timeouts explicitly. [V4L2 compressed formats](https://docs.kernel.org/userspace-api/media/v4l/pixfmt-compressed.html) · [videobuf2](https://docs.kernel.org/driver-api/media/v4l2-videobuf2.html)
5. **Replace the Pro's input to Droprcam.** Read encoded buffers from V4L2 and feed the existing single-reader RTSP publisher. Preserve hardware-derived frame timing through conversion to the 90 kHz RTP clock, reset timestamp state on encoder restart, and resume at a decodable keyframe with SPS/PPS. Keep counters for sensor frames, DSP completions, frames handed to userspace and drops. Rate-limit errors forwarded over USB. These counters distinguish a camera stall from a slow viewer.

## Engineering estimate

These are planning estimates, not measured porting times. One engineer-day is one focused working day for an engineer familiar with ARM board bring-up and Linux media drivers. The ranges assume a spare Pro v3, serial access, bench equipment, and sufficiently complete, usable A5s board and media sources. They cover one stream profile and the existing local features. Implementation rows include developer bench checks. The separate test budget covers qualification and analysis. Procurement, waiting for source, upstream review and ongoing kernel maintenance have separate schedules.

| Work item | Engineer-days | Evidence that the work is complete |
|---|---:|---|
| Inventory, source search and stock baseline | 2–5 | Matching versions, artifacts and source coverage documented. Video, audio and clocks measured on stock. Explicit decision on whether the source-backed estimate applies. |
| Recovery and boot path | 2–5 | Known-good stock recovery demonstrated on the spare. Bootloader image format and alternate boot path established. |
| A5s/Coconut platform and minimal root filesystem | 6–15 | Reproducible ARMv6 build boots to serial with usable timers, interrupts, clocks and the correct memory reservations. |
| NAND, UBI/UBIFS and installed boot | 3–8 | ECC, partition offsets, image sizes, persistent configuration and cold boot proven. Can follow the RAM-based video prototype. |
| AR0330 and video input | 4–10 | Sensor start/stop, Bayer format, dimensions and approximately 29.97 fps input verified from counters. |
| DSP loader and command transport | 5–15 | Firmware placement, cache handling, commands, replies and interrupt completion repeat reliably after cold boot. |
| Image processing and tuning | 4–10 | Known-good exposure and color in daylight, exposure response and useful imagery in IR mode. |
| Hardware encoder and bitstream buffers | 6–18 | Self-contained H.264 capture with SPS/PPS, keyframes, frame boundaries and timestamps. Repeated start/stop releases buffers. |
| V4L2 interface, error handling and counters | 4–10 | Standard capture tools stream from the device. Slow readers, timeouts and buffer exhaustion give observable outcomes. |
| Droprcam integration | 2–5 | Pro v3 serves `/stream1` from V4L2. Existing HD path and HTTP API remain selectable by hardware profile. |
| USB gadget, Wi-Fi and host services | 3–8 | USB and Wi-Fi work independently. USB syslog, configurable NTP, RTC and reconnection survive a reboot. |
| Audio, GPIO and watchdog | 3–8 | Microphone, intercom, IR-cut, illumination, LEDs and watchdog operate with video active. |
| **Implementation subtotal** | **44–117** | Includes the 2–5 day inventory. |

**If the source search comes up short:** budget a separate **10–20 engineer-day feasibility investigation** for the missing interfaces. Target a documented memory layout, a verified DSP reply, and evidence for the next command needed to start capture. If only a subset is missing, re-estimate those rows individually. If the command transport, encoder descriptors or essential tuning code remain opaque, reconstructing them could add **30–90+ engineer-days** and still fail to yield usable video. This is a risk allowance, not a completion estimate. Decide whether to proceed on the evidence from the spare. The USB relay remains available independently.

## Test budget and acceptance criteria

| Test group | Hands-on engineer-days | Acceptance criteria |
|---|---:|---|
| Boot, recovery and persistence | 1–2 | Repeated cold boots, recovery to stock on the spare, correct root volume, USB management and retained configuration. Check watchdog recovery and RTC before NTP starts. |
| Sensor, DSP, codec and timing | 1–3 | Capture locally and decode on the server for at least **120 seconds of video time** beyond the historical ~65-second failure. Require advancing picture count, 1920×1080, baseline cadence and bitrate, plausible keyframes, and no early EOF or decoder errors. Compare daylight and IR images with stock. |
| Audio, controls and transport | 2–5 | Test `/mic` and `/intercom` while capturing. Confirm 48 kHz hardware audio and stable sensor cadence. Exercise HTTP controls, single and concurrent viewers, USB TCP/UDP and Wi-Fi TCP/UDP. Record Wi-Fi UDP loss separately against its stock baseline. Check the HD startup path for regressions. |
| Restarts, backpressure and resources | 2–4 | Cycle stream start/stop, disconnect a slow viewer, reconnect Wi-Fi and restart the daemon. Confirm clean buffers, bounded memory, actionable counters over USB and recovery to a decodable keyframe. Exercise the 32-bit timestamp wrap with a deterministic test or a run crossing the boundary. |
| Soak, comparison and report | 1–3 | Run the existing **eight-hour Wi-Fi/TCP soak** with USB syslog and a second viewer. Compare decoded frames, elapsed media time, warnings, interruptions, restarts and memory with the stock run. Require zero unexplained stalls, decoder errors or daemon restarts. Confirm reception of camera logs and time sync throughout. |
| **Qualification subtotal** | **7–17** | Allow at least eight elapsed hours per soak, plus reruns after fixes. An eight-hour run alone cannot cover the full 32-bit 90 kHz wrap period of about 13 h 15 min. |

Use the host's UTC receive times to align `events.jsonl`, `summary.json` and camera syslog. A clean process exit can occur after an early EOF, and a successful RTSP reconnect can conceal an interruption. Retain the frame count and media duration for each run. [Verification and soak commands](wiki/HOWTO.md) · [Soak monitor](tools/stream-soak.py)

**Total with usable source: 44–117 implementation days + 7–17 qualification days = 51–134 engineer-days**, roughly 10–27 full-time engineering weeks. Review that estimate after source inventory, again after the first real DSP reply, and again after the first locally decoded 1080p clip. The clip is the point at which spending time on installed boot, network delivery and long-duration qualification becomes justified.
