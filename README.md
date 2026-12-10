# OpenStrain

OpenStrain is a free, MIT-licensed iPhone app for tracking Recovery, Sleep and Strain, and logging strength training. It reads standard Bluetooth heart-rate straps, including WHOOP 4.0 and WHOOP 5.0 Peak / MG when heart-rate broadcast is enabled. The app runs offline and keeps its database on your iPhone. Apple Health is optional.

Open **Settings → Bluetooth strap** to select a band, scan and connect (or tap **Pair with iPhone** on iOS 26+ to use AccessorySetupKit for resilient background reconnection). The screen shows live heart rate, rolling RMSSD and the number of beat intervals used. For WHOOP, it also offers a history request, battery and firmware reads, and haptic controls. Support for proprietary commands varies by device and firmware. The standard Bluetooth stream continues when the firmware gates history.

Wear your strap and keep your iPhone within Bluetooth range overnight. When the app sees a sustained heart-rate drop and a clear rise in the morning, it can estimate one sleep interval using WHOOP 5.0 heart rate. Available nightly beats supply RMSSD, and Recovery uses your baseline once enough nights have accrued. Imported and Apple Health sleep take precedence. The estimate has no sleep stages.

You can import your own WHOOP CSV or ZIP export from the strap screen. You can also opt in to copying newly recorded or decoded heart-rate samples to Apple Health. OpenStrain also supports data export, manual workout logging and a sample dataset.

## Install from Xcode

Requires an iPhone running iOS 17 or later, a Mac with Xcode, and an Apple account for signing onto a device. A simulator build needs no Apple account.

```sh
scripts/bootstrap.sh
open OpenStrain.xcodeproj
```

Add your Apple account in Xcode Settings → Accounts. Enable Developer Mode on your iPhone, connect it to your Mac, then select your Personal Team and run the **OpenStrain** scheme on the phone. Put your signing settings in the git-ignored `Config/Local.xcconfig` so regenerating the project preserves them. If your signer cannot provision HealthKit, set `OPENSTRAIN_HEALTHKIT = NO`, regenerate, and rebuild. Bluetooth remains available. [Signing guide](docs/SIGNING.md)

## SideStore and AltStore

1. Build an iPhone archive from the `OpenStrain` scheme in Xcode. Use Xcode Organizer to export an IPA for your signing setup. Sign with a profile that allows the selected app entitlements. Build with HealthKit disabled if your sideloading profile does not support it.
2. Follow your store's setup guide. In **My Apps**, tap **+** and select your IPA. Keep the same app identifier on refresh and reinstallation to preserve the local database. [SideStore](https://docs.sidestore.io/) · [AltStore Classic](https://faq.altstore.io/altstore-classic)
3. Refresh before the signing profile expires. A free Personal Team typically expires after seven days. With AltStore Classic, leave AltServer running and reachable as described in its guide. With SideStore, use the connection or VPN setup required by your version.
4. To AutoRenew, enable the installer's background refresh where supported. A SideStore version that exposes **Refresh All Apps** in Shortcuts can also run that action from a daily personal automation. Check the expiration date in **My Apps** after the first scheduled renewal and use **Refresh All** manually if needed. Xcode users renew by running the same signed target again.

See the [protocol reference](docs/PROTOCOL.md), [independence and safety disclaimer](DISCLAIMER.md) and [MIT license](LICENSE).

## Development

```sh
(cd Packages/WhoopBLE && swift test)
(cd Packages/SyncEngine && swift test)
scripts/ci.sh --skip-ui
```
