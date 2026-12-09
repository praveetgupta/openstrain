import CoreModels
import Foundation

/// The unit weights are shown and typed in. Storage is always kilograms.
enum WeightUnit: Equatable, Sendable {
    case kilograms, pounds

    static let kilogramsPerPound = 0.45359237

    init(_ system: UnitSystem) {
        self = system == .imperial ? .pounds : .kilograms
    }

    var symbol: String { self == .kilograms ? "kg" : "lb" }

    /// A stored weight in this unit, rounded to one decimal so typed values come back unchanged.
    func display(kilograms: Double) -> Double {
        let value = self == .kilograms ? kilograms : kilograms / Self.kilogramsPerPound
        return (value * 10).rounded() / 10
    }

    func kilograms(display value: Double) -> Double {
        self == .kilograms ? value : value * Self.kilogramsPerPound
    }
}

enum TrainFormat {
    /// "82.5 kg", "180 lb".
    static func weight(_ kilograms: Double, unit: WeightUnit) -> String {
        "\(number(unit.display(kilograms: kilograms))) \(unit.symbol)"
    }

    /// "80 kg × 8", "10 reps", "60 s".
    static func set(reps: Int?, weightKg: Double?, durationSeconds: Double?, unit: WeightUnit) -> String {
        if let reps {
            if let weightKg, weightKg > 0 { return "\(weight(weightKg, unit: unit)) × \(reps)" }
            return reps == 1 ? "1 rep" : "\(reps) reps"
        }
        if let durationSeconds { return "\(number(durationSeconds)) s" }
        return "–"
    }

    /// "1:05:09" or "42:07".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        let tail = String(format: "%02d:%02d", minutes, secs)
        return hours > 0 ? "\(hours):\(tail)" : "\(minutes):\(String(format: "%02d", secs))"
    }

    /// "Strain 9.4" once the day has been scored, else "Load ×1.2" (against the typical session).
    static func effort(of workout: Workout) -> String? {
        if let strain = workout.strain { return "Strain " + String(format: "%.1f", strain) }
        return workout.muscularLoad.map { "Load ×\(number($0))" }
    }

    /// A plate or bar weight with up to two decimals: "20", "2.5", "1.25".
    static func plate(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return (rounded * 10).rounded() == rounded * 10 ? String(format: "%.1f", rounded) : String(format: "%.2f", rounded)
    }

    /// A number without a trailing ".0".
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    static func record(_ record: PersonalRecord, unit: WeightUnit) -> String {
        switch record.kind {
        case .weight: "Heaviest weight: \(weight(record.value, unit: unit))"
        case .e1rm: "Estimated 1RM: \(weight(record.value, unit: unit))"
        case .repsAtWeight:
            if let at = record.atWeightKg, at > 0 {
                "Most reps at \(weight(at, unit: unit)): \(number(record.value))"
            } else {
                "Most reps: \(number(record.value))"
            }
        case .volumeSession: "Session volume: \(weight(record.value, unit: unit))"
        }
    }
}
