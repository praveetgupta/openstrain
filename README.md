# OpenStrain

> **Your wearable. Your biometrics. Your iPhone. Open-source, offline, zero subscription.**

OpenStrain is a free, MIT-licensed, local-first iOS companion for **WHOOP 5.0 Peak / MG**, **WHOOP 4.0**, **standard Bluetooth Low Energy heart-rate straps (`0x180D`)**, and **Apple Health** — combining transparent Recovery, Sleep, and Strain scoring with a full strength-training engine.

Everything stays in a local SQLite database on your iPhone. No cloud account. No tracking. No paywall.

## Two-Layer WHOOP BLE Architecture

1. **Layer 1 — Permanent Standard BLE Floor (`0x180D` / `0x2A37`, works even on locked firmware `50.43.x+`):**
   - Streams live heart rate and beat-to-beat R-R intervals (~1 Hz) in the background using CoreBluetooth + AccessorySetupKit.
   - Handles WHOOP 5.0/MG's millisecond R-R unit quirk cleanly.
   - Reconstructs nightly **RMSSD HRV**, **Resting HR**, **full Recovery**, **HR-only Sleep**, and **workout Strain** even when flash history offload is unavailable.
2. **Layer 2 — Clean-Room Strap Offload (`fd4b0001…` for 5.0/MG, `61080001…` for 4.0):**
   - Pure-Swift protocol decoder + flash history offload, battery status, haptic buzz, and silent firmware alarm on unlocked straps.
   - Automatically detects firmware lock states (`SEND_HISTORICAL_DATA` empty) and falls back gracefully to Layer 1.

## Build & Run

```sh
scripts/bootstrap.sh      # install XcodeGen + SwiftLint if needed, generate OpenStrain.xcodeproj
scripts/ci.sh --skip-ui   # lint, build, run unit & package tests
open OpenStrain.xcodeproj
```

To install on your own iPhone with a free Apple ID (no paid Developer Account required): see [docs/SIGNING.md](docs/SIGNING.md).

See [DISCLAIMER.md](DISCLAIMER.md) and [LICENSE](LICENSE).
