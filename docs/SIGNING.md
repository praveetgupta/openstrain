# Signing OpenStrain

The OpenStrain scheme builds for an iPhone running iOS 17 or later. Simulator builds use local signing and need no Apple account.

## Sign for your iPhone

1. In Xcode → Settings → Accounts, add your Apple account. Enable Developer Mode on your iPhone, then connect it and tap **Trust** when prompted.
2. Run `scripts/bootstrap.sh` and open `OpenStrain.xcodeproj`. Make sure your signing certificate exists by selecting your team in the OpenStrain target's Signing & Capabilities pane.
3. Use `scripts/find_team.sh` and `scripts/set_team.sh` to save your team locally. Or copy `Config/Local.xcconfig.example` to the git-ignored `Config/Local.xcconfig`, set `DEVELOPMENT_TEAM`, and regenerate the project with `scripts/bootstrap.sh`.
4. Select **OpenStrain** and your iPhone, then press Run. If your iPhone asks you to trust the developer, open Settings → General → VPN & Device Management.

If Xcode says that the default bundle identifier is unavailable to your team, set `OPENSTRAIN_BUNDLE_ID` in `Config/Local.xcconfig` to an identifier you control. Keep that identifier and team for future installs and refreshes. A free Personal Team typically requires re-signing about once a week. Export important data from Settings before changing signing identities or removing the app.

## HealthKit entitlements

HealthKit is enabled by default. If your provisioning profile cannot sign it, set `OPENSTRAIN_HEALTHKIT = NO` in `Config/Local.xcconfig` and regenerate the project. The Bluetooth strap, CSV/ZIP import, scoring and workout logging are available in either build. `PAID_DEV_ACCOUNT = YES` is for a team that can provision HealthKit background delivery.

| Configuration | HealthKit entitlement |
|---|---|
| `OPENSTRAIN_HEALTHKIT = NO` | None |
| `OPENSTRAIN_HEALTHKIT = YES` | Read and write |
| HealthKit enabled with `PAID_DEV_ACCOUNT = YES` | Read, write and background delivery |

## Watch target and build folders

The companion watch app builds separately with the **OpenStrainWatch** scheme. Install the iPhone app first and select your paired Apple Watch when running the watch scheme. Building the iPhone app does not embed the Watch app.

Keep checkouts and derived data outside Desktop, Documents and Downloads. The CI scripts use a unique build folder under `~/Library/Developer/Xcode/DerivedData`. When invoking `xcodebuild` yourself, pass `-derivedDataPath` and `-IDEBuildLocationStyle=Unique`.

[SideStore and AltStore installation](../README.md#sidestore-and-altstore)
