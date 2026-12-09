# Signing: free Personal Team now, paid team for release

Status on 7 Dec 2026:

| Question | Answer |
|---|---|
| Builds and runs in the iOS Simulator with the HealthKit entitlement, no team | **Yes** (checked by `scripts/ci.sh`) |
| Xcode signs the HealthKit entitlement for an iPhone on a free Personal Team | **Not tested yet: device test DT-1** |
| HealthKit returns data on the iPhone on a free Personal Team | **Not tested yet: device test DT-1** |

DT-1 fills in the last two rows. Until then the rest of this page is the plan, not a result.

## 1. Simulator (no Apple account needed)

```sh
scripts/bootstrap.sh
open OpenStrain.xcodeproj      # pick an iPhone Simulator, press Run
```

`DEVELOPMENT_TEAM` is empty by default. Simulator builds are signed locally and still carry the
HealthKit entitlement, so the probe works there (the Simulator's Health database is empty until
you add data in its Health app).

## 2. Your iPhone with a free Personal Team

One-time setup:

1. Xcode → Settings → Accounts → add your Apple ID. A team named "<your name> (Personal Team)" appears.
2. iPhone: plug in, tap Trust, then Settings → Privacy & Security → Developer Mode → On (the phone restarts).
3. Tell the project your team ID:
   ```sh
   scripts/find_team.sh        # lists the team IDs in your keychain
   scripts/set_team.sh         # writes Config/Local.xcconfig and regenerates the project
   ```
   `scripts/find_team.sh` finds nothing until Xcode has created a signing certificate. If so:
   open the project, select the OpenStrain target → Signing & Capabilities → pick your Personal
   Team once, build to the phone, then run `scripts/set_team.sh`.

   Always set the team through `Config/Local.xcconfig`. A team picked in Xcode's UI is stored in
   the generated project and is lost the next time `scripts/bootstrap.sh` runs.

Every time:

1. `scripts/bootstrap.sh`, open `OpenStrain.xcodeproj`, choose your iPhone as the destination, press Run.
2. First install only: on the iPhone, Settings → General → VPN & Device Management → your
   Apple ID → Trust.

From Terminal (what the device-test agent does):

```sh
xcrun devicectl list devices                         # find the iPhone's identifier
xcodebuild -project OpenStrain.xcodeproj -scheme OpenStrain \
  -destination 'platform=iOS,id=<UDID>' -allowProvisioningUpdates \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/OpenStrain-device \
  -IDEBuildLocationStyle=Unique build
xcrun devicectl device install app --device <UDID> \
  ~/Library/Developer/Xcode/DerivedData/OpenStrain-device/Build/Products/Debug-iphoneos/OpenStrain.app
xcrun devicectl device process launch --device <UDID> com.praveetgupta.openstrain
```

Limits of a free Personal Team:

- The provisioning profile lasts **7 days**. After that the app stops opening; build and run
  again from Xcode. Data in the app is kept as long as you do not delete the app.
- A free team can register only a few new bundle IDs per week. Keep `com.praveetgupta.openstrain`.
  If Xcode says "Failed to register bundle identifier", someone else's team already uses that
  ID: set `OPENSTRAIN_BUNDLE_ID` in `Config/Local.xcconfig` to something unique.

## 3. Entitlements per build variant

The entitlements file is selected by two settings in `Config/App.xcconfig`, which you override in
`Config/Local.xcconfig`:

| `OPENSTRAIN_HEALTHKIT` | `PAID_DEV_ACCOUNT` | File in `App/Support/Entitlements/` | Entitlements |
|---|---|---|---|
| `YES` (default) | `NO` (default) | `HK_YES-PAID_NO.entitlements` | `com.apple.developer.healthkit` |
| `NO` | `NO` | `HK_NO-PAID_NO.entitlements` | none |
| `YES` | `YES` | `HK_YES-PAID_YES.entitlements` | `com.apple.developer.healthkit`, `com.apple.developer.healthkit.background-delivery` |

What the free-team build deliberately leaves out, because a Personal Team cannot sign it:

| Capability | Free Personal Team | Where it lives |
|---|---|---|
| HealthKit (read, write strength workouts) | to be confirmed by DT-1 | default build |
| HealthKit background delivery | no | `PAID_DEV_ACCOUNT` |
| In-App Purchase against the App Store (StoreKit configuration files still work in Xcode) | no | `PAID_DEV_ACCOUNT` |
| Push notifications (APNs) | no | not used |
| iCloud / CloudKit | no | not used (health data must not go to iCloud) |
| Sign in with Apple | no | not used |
| App Groups | not used unless a device test proves it signs | not used |
| Local notifications, Live Activities without push | yes (no entitlement needed) | default build |

## 4. If Xcode refuses to sign HealthKit on the free team

The symptom is a signing error in Xcode or `xcodebuild` that mentions HealthKit, for example
"Personal development teams ... do not support the HealthKit capability" or a provisioning
profile that "doesn't include the com.apple.developer.healthkit entitlement". Copy the exact
text into the DT-1 report. Do not work around it.

To keep testing on the phone without HealthKit:

```
// Config/Local.xcconfig
OPENSTRAIN_HEALTHKIT = NO
```

then `scripts/bootstrap.sh` and run again. The app then has no HealthKit code in it (Settings
shows "HealthKit in this build: No") and works from manual logging, an Apple Health export
import or sample data. Per the plan, the owner then enrols in the paid program on Wed 9 Dec.

## 5. After enrolling in the Apple Developer Program

```
scripts/find_team.sh                  # lists your teams; pick the paid one
scripts/enable_paid.sh <TEAM_ID>      # sets the team and PAID_DEV_ACCOUNT = YES, regenerates the project
scripts/enable_paid.sh --status       # shows what is set
scripts/enable_paid.sh --off          # back to the free-team build
```

The script only edits `Config/Local.xcconfig` (git-ignored). With `PAID_DEV_ACCOUNT = YES`:

- the app is signed with the HealthKit background-delivery entitlement;
- OpenStrain Pro is sold through the App Store (product ID `pro_lifetime`, a non-consumable you
  create in App Store Connect), and the Pro features are locked until it is bought;
- with `NO` there is no store and nothing is locked, so the free-team build stays fully usable.

Running from Xcode uses the local catalogue `Config/Products.storekit` instead of the App Store,
so you can try the paywall in the Simulator before the product exists in App Store Connect. To
clear a test purchase: Xcode → Debug → StoreKit → Manage Transactions.

## 6. Build-folder rules on this Mac

- Do not build into `~/Desktop`, `~/Documents` or `~/Downloads`: package tests hang in the
  Simulator (details in `docs/ARCHITECTURE.md`). The scripts build under `~/Library`.
- Xcode on this Mac has a custom build location (Settings → Locations → Derived Data →
  Advanced → Custom, relative to Derived Data). With it, builds started from the Xcode window
  for any checkout of this project share one `Build/Products` folder. Build one checkout at a
  time from the Xcode window. The scripts are not affected (`-IDEBuildLocationStyle=Unique`).

## 7. Watch app (stretch item M13-lite)

The watch companion is its own target, `OpenStrainWatch`, with bundle ID
`<your bundle ID>.watchkitapp`. Its code is in `WatchApp/`.

- **It is not inside the iPhone app.** Building or installing the iPhone app never builds or
  signs the watch app, so a watch signing problem cannot stop the iPhone build.
- **Run it:** in Xcode pick the scheme **OpenStrainWatch** and your Apple Watch as the run
  destination. Xcode installs it through the paired iPhone. Install the iPhone app first.
- **Free Personal Team:** the watch app is a second App ID with HealthKit. A free team limits
  how many App IDs it can create per week and how many of its apps a device can hold at once;
  phone plus watch uses two. If Xcode refuses HealthKit for the watch app, the
  same switch as for the phone applies (`OPENSTRAIN_HEALTHKIT = NO`), and the watch app then
  cannot record a workout: drop M13-lite.
- **Not verified:** whether the phone and watch apps can talk to each other (WatchConnectivity)
  when the watch app is installed this way rather than inside the iPhone app. If they cannot,
  add `- target: OpenStrainWatch` to the `OpenStrain` target's `dependencies` in `project.yml`
  and run `scripts/bootstrap.sh`; Xcode then embeds and installs the watch app with the phone
  app. Both are checked in the watch part of the device test.
- **Simulator:** this Mac has no watchOS Simulator runtime, so the watch app is compiled by
  `scripts/ci.sh` but never run here. To run it in a Simulator: Xcode → Settings → Components
  → watchOS (several GB).
