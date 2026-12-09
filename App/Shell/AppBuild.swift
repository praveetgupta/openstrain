import Foundation

/// Compile-time switches, set in Config/App.xcconfig (see docs/SIGNING.md).
///
/// Swift packages do not see the app target's compilation conditions, so the app reads the flags
/// here and passes them into packages as plain values.
enum AppBuild {
    /// `true` once the owner has enrolled in the paid Apple Developer Program and run
    /// `scripts/enable_paid.sh`. Gates background delivery, StoreKit and other paid-only capabilities.
    static let paidDevAccount: Bool = {
        #if PAID_DEV_ACCOUNT
        true
        #else
        false
        #endif
    }()

    /// `false` when the build was made with `OPENSTRAIN_HEALTHKIT = NO` (no HealthKit entitlement).
    static let healthKitCompiledIn: Bool = {
        #if HEALTHKIT_ENABLED
        true
        #else
        false
        #endif
    }()

    static var versionDescription: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
