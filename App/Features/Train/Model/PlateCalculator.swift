import Foundation

/// Which plates go on each side of a bar for a target weight.
enum PlateCalculator {
    struct Result: Equatable, Sendable {
        /// Plates for one side, heaviest first, in the unit the calculation was made in.
        var perSide: [Double]
        /// The weight the bar reaches with those plates.
        var loadedWeight: Double
        /// Target minus loaded weight: what the available plates cannot make up. Never negative.
        var shortfall: Double
    }

    /// Plate sizes found in most gyms.
    static func standardPlates(_ unit: WeightUnit) -> [Double] {
        unit == .kilograms ? [25, 20, 15, 10, 5, 2.5, 1.25] : [45, 35, 25, 10, 5, 2.5]
    }

    static func barChoices(_ unit: WeightUnit) -> [Double] {
        unit == .kilograms ? [20, 15, 10] : [45, 35, 15]
    }

    /// Largest plates first. Returns `nil` when the target is lighter than the bar.
    static func plates(target: Double, bar: Double, available: [Double]) -> Result? {
        guard target.isFinite, bar >= 0, target >= bar else { return nil }
        var remaining = (target - bar) / 2
        var perSide: [Double] = []
        for plate in available.filter({ $0 > 0 }).sorted(by: >) {
            while remaining + 1e-9 >= plate {
                perSide.append(plate)
                remaining -= plate
            }
        }
        let loaded = bar + 2 * perSide.reduce(0, +)
        return Result(perSide: perSide, loadedWeight: loaded, shortfall: max(0, ((target - loaded) * 1000).rounded() / 1000))
    }

    /// "2 × 20, 1 × 5, 1 × 2.5" for one side.
    static func describe(_ perSide: [Double]) -> String {
        var counts: [(plate: Double, count: Int)] = []
        for plate in perSide {
            if let last = counts.indices.last, counts[last].plate == plate {
                counts[last].count += 1
            } else {
                counts.append((plate, 1))
            }
        }
        return counts.map { "\($0.count) × \(TrainFormat.plate($0.plate))" }.joined(separator: ", ")
    }
}
