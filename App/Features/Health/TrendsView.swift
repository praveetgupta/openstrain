import SwiftUI

/// Trends tab: score trends and Health Monitor (lane A, M7) and the weekly report (lane B, M11-lite).
struct TrendsView: View {
    var body: some View {
        List {
            NavigationLink("Scores") {
                ScoreTrendsView()
            }
            .accessibilityIdentifier("trends.scores")
            NavigationLink("Health Monitor") {
                HealthMonitorView()
            }
            .accessibilityIdentifier("trends.healthMonitor")
            NavigationLink("Weekly report") {
                ReportsRootView()
            }
        }
        .navigationTitle("Trends")
    }
}
