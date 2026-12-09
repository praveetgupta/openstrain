import CoreModels
import Foundation

/// The profile as typed into the form: text fields in the user's units. Everything is optional;
/// each value only makes a formula more personal.
struct ProfileDraft: Equatable, Sendable {
    enum Issue: Error, Equatable, CaseIterable {
        case birthYear, height, weight, maxHeartRate, restingHeartRate, sleepNeed

        var message: String {
            switch self {
            case .birthYear: "Enter a birth year as four digits, for an age between 10 and 110."
            case .height: "Enter a height between 100 and 250 cm (39 and 98 in)."
            case .weight: "Enter a weight between 25 and 350 kg (55 and 770 lb)."
            case .maxHeartRate: "Enter a maximum heart rate between 120 and 230 bpm."
            case .restingHeartRate: "Enter a resting heart rate between 30 and 110 bpm."
            case .sleepNeed: "Enter a sleep need between 5 and 10 hours."
            }
        }
    }

    static let centimetresPerInch = 2.54
    static let kilogramsPerPound = 0.453_592_37

    var sex: SexForFormulas
    var units: UnitSystem
    var birthYear: String
    /// cm, or inches with imperial units.
    var height: String
    /// kg, or lb with imperial units.
    var weight: String
    var maxHeartRate: String
    var restingHeartRate: String
    var sleepNeedHours: String

    init(_ profile: UserProfile = UserProfile()) {
        sex = profile.sexForFormulas
        units = profile.units
        birthYear = profile.birthYear.map(String.init) ?? ""
        let imperial = profile.units == .imperial
        height = Self.text(profile.heightCm.map { imperial ? $0 / Self.centimetresPerInch : $0 }, decimals: imperial ? 1 : 0)
        weight = Self.text(profile.weightKg.map { imperial ? $0 / Self.kilogramsPerPound : $0 }, decimals: 1)
        maxHeartRate = Self.text(profile.maxHeartRateOverride, decimals: 0)
        restingHeartRate = Self.text(profile.restingHeartRateOverride, decimals: 0)
        sleepNeedHours = Self.text(profile.sleepBaselineOverrideSeconds.map { $0 / 3600 }, decimals: 2)
    }

    var heightUnit: String { units == .imperial ? "in" : "cm" }
    var weightUnit: String { units == .imperial ? "lb" : "kg" }

    /// Changes the unit system and converts what is already typed, so the meaning stays the same.
    mutating func switchUnits(to system: UnitSystem) {
        guard system != units else { return }
        let toImperial = system == .imperial
        if let value = Self.number(height) {
            height = Self.text(toImperial ? value / Self.centimetresPerInch : value * Self.centimetresPerInch, decimals: toImperial ? 1 : 0)
        }
        if let value = Self.number(weight) {
            weight = Self.text(toImperial ? value / Self.kilogramsPerPound : value * Self.kilogramsPerPound, decimals: 1)
        }
        units = system
    }

    /// The profile to store, or the first field that cannot be right. Empty fields are "not given".
    func profile(currentYear: Int) -> Result<UserProfile, Issue> {
        var profile = UserProfile(sexForFormulas: sex, units: units)
        let imperial = units == .imperial

        if !birthYear.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let year = Int(birthYear.trimmingCharacters(in: .whitespaces)), (currentYear - 110...currentYear - 10).contains(year) else {
                return .failure(.birthYear)
            }
            profile.birthYear = year
        }
        switch Self.field(height, scale: imperial ? Self.centimetresPerInch : 1, range: 100...250) {
        case .success(let value): profile.heightCm = value
        case .failure: return .failure(.height)
        }
        switch Self.field(weight, scale: imperial ? Self.kilogramsPerPound : 1, range: 25...350) {
        case .success(let value): profile.weightKg = value
        case .failure: return .failure(.weight)
        }
        switch Self.field(maxHeartRate, scale: 1, range: 120...230) {
        case .success(let value): profile.maxHeartRateOverride = value
        case .failure: return .failure(.maxHeartRate)
        }
        switch Self.field(restingHeartRate, scale: 1, range: 30...110) {
        // The two ranges do not overlap, so a resting value is always below a maximum.
        case .success(let value): profile.restingHeartRateOverride = value
        case .failure: return .failure(.restingHeartRate)
        }
        switch Self.field(sleepNeedHours, scale: 3600, range: 5 * 3600...10 * 3600) {
        case .success(let value): profile.sleepBaselineOverrideSeconds = value
        case .failure: return .failure(.sleepNeed)
        }
        return .success(profile)
    }

    private struct OutOfRange: Error {}

    /// An empty field is nil; a number is scaled to the stored unit and must lie in `range`.
    private static func field(_ text: String, scale: Double, range: ClosedRange<Double>) -> Result<Double?, OutOfRange> {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .success(nil) }
        guard let typed = number(text) else { return .failure(OutOfRange()) }
        let value = typed * scale
        // Half a unit of slack, so a value converted to other units and back is still accepted.
        return range.contains(value) || range.contains((value * 2).rounded() / 2) ? .success(value) : .failure(OutOfRange())
    }

    /// Reads "72", "72.5" and "72,5".
    static func number(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    private static func text(_ value: Double?, decimals: Int) -> String {
        guard let value else { return "" }
        let text = String(format: "%.\(decimals)f", value)
        guard text.contains(".") else { return text }
        // "72.0" reads better as "72".
        let trimmed = text.replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
        return trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
    }
}
