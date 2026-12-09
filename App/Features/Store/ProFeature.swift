import Foundation

/// What OpenStrain Pro adds to the free app (docs/LAUNCH.md §4). Everything not listed here is
/// free: Today's scores, the detail screens, workout logging, 30 days of history, the heatmap of
/// a single workout, the journal, Apple Health sync and deleting your data.
enum ProFeature: String, CaseIterable, Identifiable, Sendable {
    case unlimitedHistory
    case weeklyMuscleMap
    case muscleFreshness
    case progressionSuggestions
    case whoopImport
    case dataExport
    case multipleDevices

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unlimitedHistory: "Unlimited history and trends"
        case .weeklyMuscleMap: "Weekly muscle map"
        case .muscleFreshness: "Muscle freshness"
        case .progressionSuggestions: "Progression suggestions"
        case .whoopImport: "WHOOP export import"
        case .dataExport: "Data export"
        case .multipleDevices: "Multiple devices"
        }
    }

    var detail: String {
        switch self {
        case .unlimitedHistory: "Trends beyond 30 days for your scores and vitals."
        case .weeklyMuscleMap: "What your training hit this week, muscle by muscle."
        case .muscleFreshness: "Which muscles are fresh and which are still recovering."
        case .progressionSuggestions: "The weight and reps to aim for in your next session."
        case .whoopImport: "Bring in the CSV files of your own WHOOP export."
        case .dataExport: "Everything the app stores about you as CSV and JSON."
        case .multipleDevices: "Choose which device drives Recovery and how sources are ordered."
        }
    }

    var symbol: String {
        switch self {
        case .unlimitedHistory: "chart.xyaxis.line"
        case .weeklyMuscleMap: "figure.strengthtraining.traditional"
        case .muscleFreshness: "bolt.heart"
        case .progressionSuggestions: "arrow.up.right"
        case .whoopImport: "square.and.arrow.down"
        case .dataExport: "square.and.arrow.up"
        case .multipleDevices: "applewatch.side.right"
        }
    }

    /// Days of history the free app shows.
    static let freeHistoryDays = 30
}
