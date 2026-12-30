<div align="center">

# fk-samsung

[简体中文](README.md) | **English** | [日本語](README_JA.md) | [한국어](README_KO.md)

[![Release](https://img.shields.io/github/v/release/39miku39ing/fk-samsung?style=flat-square)](https://github.com/39miku39ing/fk-samsung/releases)
[![License: GPL-3.0](https://img.shields.io/github/license/39miku39ing/fk-samsung?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Samsung%20One%20UI%20(Root)-1428A0?style=flat-square)](#compatibility)
[![CI](https://img.shields.io/github/actions/workflow/status/39miku39ing/fk-samsung/build.yml?style=flat-square&label=Build)](https://github.com/39miku39ing/fk-samsung/actions)

**Universal Samsung Galaxy One UI Thermal Unlock, Full-Speed Fast Charging & Cross-Kernel LKM Auto-Patcher (WebUI)**

</div>

---

## Key Features

1. **Dynamic Device-Specific Mercury Thermal Offset (v1 & v2)**
   - Automatically backs up stock `/vendor/etc/mercury*.json` on install and generates per-device **Plan B (`-8°C` balanced)** and **Plan C (`-14°C` full unlock)** presets via `patch_mercury.awk`, with rebootless hot-switching and stock restoration in WebUI.
2. **Cross-Kernel LKM Auto-Adaptation Engine ([`lkm_autopatch/`](lkm_autopatch/))**
   - Full open-source Go + ARM64 assembly engine alongside 9 prebuilt flagship kernel profiles.
   - Automatically analyzes your phone's `/vendor_dlkm/lib/modules/sec-battery.ko` and DT-matched wireless charger driver on install or OTA, validates `vermagic` / KCFI / `MODVERSIONS`, and builds kernel-matched `.ko` modules on-device in milliseconds:
     - **Wired PPS DC Step Unlock (`dc_step_unlock.ko`)**: lifts wired fast-charging step-down throttling (25W/45W/60W & Fold dual-cell); restores stock values on unload.
     - **Qi2 MPP Wireless Unlock (`qi2_mpp_unlock.ko`)**: unlocks `mpp_disable` when present in Device Tree and supports magnetic cover simulation.
   - Multi-gate safety checks safely skip `.ko` loading on unsupported layouts or legacy non-GKI kernels (never blind-writes or bootloops).
3. **Real Thermistor Hard-Cutoff Safety Guard**
   - Parses Device Tree ADC thermistor tables + IIO real battery temperature nodes ([`sensor_probe.sh`](module/sensor_probe.sh)).
   - [`charging_guard.sh`](module/charging_guard.sh) enforces a hardware-backed `46.0°C` (configurable) hard cutoff and verifies override release via [`recovery.sh`](module/recovery.sh).
4. **One UI Switches & High Touch Sampling Rate (TSP)**
   - Live controls for SDHMS/SSRM bypass, SIOP 100% lock, GOS toggle, Light Performance mode, fast-charging preferences (atomic pre-change backup + verified rollback), and native TSP high touch sampling rate with screen-on pulse keep-alive.
5. **Real-Time WebUI**
   - Works out-of-the-box in KernelSU / APatch / WebUI X with live telemetry and one-click diagnostic log export.

---

## Compatibility

- **Root Frameworks**: Magisk / KernelSU (including late-load) / APatch / NoMount.
- **Prebuilt & Verified Devices**: Galaxy S26 Ultra (6.12), S25 Ultra / S25 Edge (6.6), S24 Ultra (6.1), S23 Ultra (5.15), Z Fold6 / Z Fold (6.1 / 6.12), S20 (4.19 non-GKI fallback).
- **Auto-Adapted Devices**: Most Snapdragon / Exynos Samsung Galaxy GKI devices (Linux 5.15 / 6.1 / 6.6 / 6.12+).

## Installation & Build from Source

1. Download `fk-samsung-v*.zip` from [Releases](https://github.com/39miku39ing/fk-samsung/releases), remove conflicting thermal modules, flash, and reboot.
2. To build reproducibly from source (requires Go 1.22+, `zip`, `sh`):
   ```bash
   ./scripts/build.sh
   ```

## Disclaimer & License

Higher performance and full-speed charging generate more heat; use a cooler or lower the thermal cutoff in WebUI if needed. Licensed under [GNU GPL v3.0](LICENSE). Author: @爱丽数码.
