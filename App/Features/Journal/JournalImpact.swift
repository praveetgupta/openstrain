import Foundation

/// How a yes/no behaviour goes together with Recovery (spec §7.13).
///
/// Welch's t-test on the Recovery of the days answered "yes" against the days answered "no".
/// It shows an association in the user's own data, never a cause.
enum JournalImpact {
    struct Result: Equatable, Sendable {
        var yesDays: Int
        var noDays: Int
        /// Mean Recovery on "yes" days minus mean Recovery on "no" days, in percentage points.
        var difference: Double
        /// Two-sided p-value. 1 when the two groups do not vary at all.
        var pValue: Double
    }

    /// Fewest days per answer before anything is shown.
    static let minimumDaysPerAnswer = 5
    /// Only associations at least this clear are shown.
    static let maximumPValue = 0.1
    static let windowDays = 90

    /// `nil` until both answers have `minimumDaysPerAnswer` days.
    static func analyse(yes: [Double], no: [Double]) -> Result? {
        guard yes.count >= minimumDaysPerAnswer, no.count >= minimumDaysPerAnswer else { return nil }
        let (meanYes, meanNo) = (mean(yes), mean(no))
        let (errorYes, errorNo) = (variance(yes, meanYes) / Double(yes.count), variance(no, meanNo) / Double(no.count))
        let difference = meanYes - meanNo
        let standardError = (errorYes + errorNo).squareRoot()
        guard standardError > 0 else {
            return Result(yesDays: yes.count, noDays: no.count, difference: difference, pValue: difference == 0 ? 1 : 0)
        }
        let t = difference / standardError
        let degrees = (errorYes + errorNo) * (errorYes + errorNo)
            / (errorYes * errorYes / Double(yes.count - 1) + errorNo * errorNo / Double(no.count - 1))
        return Result(
            yesDays: yes.count, noDays: no.count, difference: difference,
            pValue: twoSidedP(t: t, degreesOfFreedom: degrees)
        )
    }

    static func isWorthShowing(_ result: Result) -> Bool {
        result.pValue < maximumPValue
    }

    /// Two-sided p-value of Student's t: `I_x(df/2, 1/2)` with `x = df / (df + t²)`.
    static func twoSidedP(t: Double, degreesOfFreedom: Double) -> Double {
        guard degreesOfFreedom > 0, t.isFinite else { return t.isFinite ? 1 : 0 }
        return incompleteBeta(degreesOfFreedom / (degreesOfFreedom + t * t), degreesOfFreedom / 2, 0.5)
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    /// Sample variance (n − 1).
    private static func variance(_ values: [Double], _ mean: Double) -> Double {
        values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)
    }

    /// Regularised incomplete beta function `I_x(a, b)`, by Lentz's continued fraction.
    static func incompleteBeta(_ x: Double, _ a: Double, _ b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let front = exp(lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log(1 - x))
        return x < (a + 1) / (a + b + 2)
            ? front * betaFraction(x, a, b) / a
            : 1 - front * betaFraction(1 - x, b, a) / b
    }

    private static func betaFraction(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let tiny = 1e-300
        var ratio = 1.0
        var inverse = 1 - (a + b) * x / (a + 1)
        inverse = abs(inverse) < tiny ? 1 / tiny : 1 / inverse
        var result = inverse
        for step in 1...300 {
            let index = Double(step)
            for numerator in [
                index * (b - index) * x / ((a + 2 * index - 1) * (a + 2 * index)),
                -(a + index) * (a + b + index) * x / ((a + 2 * index) * (a + 2 * index + 1))
            ] {
                inverse = 1 + numerator * inverse
                inverse = abs(inverse) < tiny ? 1 / tiny : 1 / inverse
                ratio = 1 + numerator / ratio
                if abs(ratio) < tiny { ratio = tiny }
                result *= inverse * ratio
            }
            if abs(inverse * ratio - 1) < 1e-12 { break }
        }
        return result
    }
}
