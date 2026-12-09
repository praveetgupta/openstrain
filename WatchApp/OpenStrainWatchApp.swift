import SwiftUI

/// The watch companion (M13-lite): start and finish a strength workout, see heart rate live,
/// log sets from the wrist. The iPhone app scores and stores the workout.
@main
struct OpenStrainWatchApp: App {
    @State private var recorder = WorkoutRecorder()

    var body: some Scene {
        WindowGroup {
            RootView(recorder: recorder)
        }
    }
}

struct RootView: View {
    let recorder: WorkoutRecorder

    var body: some View {
        switch recorder.phase {
        case .idle, .starting:
            StartView(recorder: recorder)
        case .running, .ending:
            ActiveWorkoutView(recorder: recorder)
        case .finished(let result):
            FinishedView(result: result) { recorder.reset() }
        }
    }
}
