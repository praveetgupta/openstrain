# Strap protocol reference

OpenStrain uses Apple's CoreBluetooth for discovery, subscriptions and background state restoration, plus AccessorySetupKit on iOS 26+ for system pairing and resilient background reconnection. The packet parsers and offload state machine are separate Swift code. The following describes the fields that OpenStrain uses.

## Standard heart rate and battery

| Service | Characteristic | Use |
|---|---|---|
| `180D` | `2A37` | Heart Rate Measurement notifications |
| `180F` | `2A19` | Battery level, a single byte from 0 to 100 |
| `180A` | `2A26` | Firmware revision string, when available |

The first Heart Rate Measurement byte is a flag field. Bit 0 sets the heart-rate value width to 16 bits, otherwise it is eight bits. Bit 2 marks support for contact detection and bit 1 reports contact. Bit 3 adds the 16-bit Energy Expended value in kilojoules. Bit 4 marks a tail of one or more 16-bit R-R intervals, oldest first. All multibyte fields are little-endian.

The Bluetooth SIG defines an R-R tick as 1/1024 of a second. Community reports show that the WHOOP 5.0/MG standard broadcast can report milliseconds directly. Reading those words as SIG ticks underestimates each interval by 2.34%. Automatic mode starts with milliseconds for the selected WHOOP 5.0 family and SIG ticks for WHOOP 4.0 and standard straps. It compares a minute of accumulated intervals to notification arrival times and switches units only when one scale is materially closer. Gaps and implausible acquisition timing reset the evidence. The 5.0 proprietary history units are SIG ticks, separate from the live broadcast quirk.

[Bluetooth SIG Heart Rate Service](https://www.bluetooth.com/specifications/specs/heart-rate-service-1-0/) · [Bluetooth SIG Battery Service](https://www.bluetooth.com/specifications/specs/battery-service-1-1/)

## Proprietary service and frame envelope

| Family | Service | Write member | Notify members |
|---|---|---|---|
| WHOOP 4.0 | `61080001-8d6d-82b8-614a-1c8cb0f8dcc6` | `0002` | `0003`, `0004`, `0005` |
| WHOOP 5.0 Peak / MG | `fd4b0001-cce1-4033-93ce-002d5875f58a` | `0002` | `0003`, `0004`, `0005`, `0007` |

Each command begins with inner bytes `23 sequence opcode`, followed by the command body. Incoming packet types include command response `24`, historical data `2F` and offload metadata `31` or `38`. A response identifies the original request sequence and result in its first two body bytes. Result 1 is success and 2 keeps the request pending for a final result.

| WHOOP 4.0 | WHOOP 5.0 Peak / MG |
|---|---|
| `AA LEN16 CRC8 INNER CRC32` | `AA 01 LEN16 HEADER16 CRC16 INNER CRC32` |
| CRC-8 polynomial `07` over the two length bytes | Modbus CRC-16 over the first six bytes |
| Length covers inner bytes plus four CRC bytes | Length covers the padded inner bytes plus four CRC bytes |
| CRC-32 covers inner bytes | CRC-32 covers inner bytes, including zero padding |

WHOOP 5.0 commands use header bytes `00 01` after the length and pad the inner command to a four-byte boundary. Both families use reflected IEEE CRC-32 for the payload. A buffer per notify characteristic validates the header before acting on the advertised length and checks CRC-32 before dispatch. Embedded `AA` bytes are ordinary payload bytes.

The history decoder extracts heart rate and R-R values from 4.0 type-24 and 5.0 type-18 biometric records. It checks the complete inner length and R-R slot count before decoding the record. WHOOP 4.0 history R-R is in milliseconds. Missing, malformed or unrecognized layouts do not become heart-rate samples.

[WHOOP 4.0 wire observations](https://github.com/OpenStrap/research/blob/HEAD/PROTOCOL.md) · [WHOOP 4.0 and 5.0 wire notes](https://github.com/eugenehp/whoop-rs#protocol-notes) · [WHOOP 5.0 wire observations](https://github.com/Sophonbot0/whoop-vault/blob/HEAD/docs/ble-raw-extraction.md)

## Commands and history lock

| Action | WHOOP 4.0 | WHOOP 5.0 |
|---|---|---|
| Hello / version | `23` / `07` | `91` |
| Battery | `1A` | `1A` |
| Data range | `22` | `22` |
| Request history | `16` | `16` |
| Haptic test | `4F` | `13` |
| Set / disable one-time alarm | `42` / `45` | `42` / `45` |
| Heart-rate broadcast | `0E` | `0E` |

The transport only sends typed commands in this table. It treats a batch end as the limit of the current transfer, saves records received by that point, and leaves the strap's history cursor alone. A firmware reply accepting an alarm does not verify that its motor will buzz when due. Test the specific strap before using it as an alarm.

When a 5.0 family strap on firmware 50.43 or newer in the 50.x series replies successfully to Hello and Battery, keeps sending valid live R-R intervals, and delivers no history packets before the request expires, the app reports a likely firmware history gate. Subsequent requests stay disabled for that connection. An explicit empty history completion, a stopped live stream and an undecodable history packet are treated separately. The app never sends membership certificate or token commands, and a history timeout does not disconnect Bluetooth.

Track overnight via live heart rate while the strap is in range. The app requires a sustained heart-rate drop, several hours of low-volatility readings, and a sustained wake rise before estimating `.asleepUnspecified`. Explicit sleep records take precedence. The inferred interval is recomputed from stored measurements, so importing explicit sleep can replace the estimate.

## Before a membership or signing profile expires

- Enable **HR Broadcast** using the official WHOOP app while it is available. Disconnect other apps or receivers and confirm that OpenStrain receives heart rate and R-R intervals.
- Download your WHOOP export and import the ZIP or CSV files. Keep a copy outside OpenStrain if you want the original archive.
- Test one overnight session with the iPhone nearby and the app running in the background. On iOS 26+, pairing with **Pair with iPhone** (AccessorySetupKit) helps iOS maintain background Bluetooth reconnection; on earlier iOS versions, force-quitting the app stops background recording.
- Export your local data before uninstalling or changing the team's app identifier. Refresh the iOS signing profile before it expires.
