import CoreModels
import DesignSystem
import SwiftUI

/// History calendar: a month with the days you trained, and that month's workouts.
struct WorkoutHistoryView: View {
    @State private var model: WorkoutHistoryModel
    private let unit: WeightUnit

    init(environment: TrainEnvironment, unit: WeightUnit) {
        self.unit = unit
        _model = State(initialValue: WorkoutHistoryModel(environment: environment))
    }

    var body: some View {
        List {
            Section {
                header
                grid
            } footer: {
                Text("Days with a strength workout are filled. Tap a day to see only its workouts.")
            }
            if model.failed {
                Section { Text("Your workouts could not be loaded.").foregroundStyle(.red) }
            }
            Section(model.selectedDay.map { "Workouts on \($0.description)" } ?? "Workouts this month") {
                if model.listed.isEmpty {
                    Text("No strength workouts.").foregroundStyle(Palette.textSecondary)
                }
                ForEach(model.listed) { workout in
                    NavigationLink {
                        WorkoutDetailView(workout: workout, environment: model.environment, unit: unit)
                    } label: {
                        HStack {
                            Text(workout.start, format: .dateTime.weekday(.wide).day().month())
                            Spacer()
                            Text([TrainFormat.effort(of: workout), TrainFormat.duration(workout.end.timeIntervalSince(workout.start))]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await model.delete(workout) } }
                    }
                }
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.reload() }
        .onDataReset {
            model.selectedDay = nil
            await model.reload()
        }
    }

    private var header: some View {
        HStack {
            Button {
                Task { await model.showMonth(offsetBy: -1) }
            } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous month")
            .accessibilityIdentifier("history.previous")
            Spacer()
            Text(model.title)
                .font(.headline)
                .accessibilityIdentifier("history.month")
            Spacer()
            Button {
                Task { await model.showMonth(offsetBy: 1) }
            } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(model.isCurrentMonth)
            .accessibilityLabel("Next month")
        }
        .buttonStyle(.borderless)
    }

    private var grid: some View {
        let trained = model.workoutDays
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
            ForEach(Array(model.grid.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
            }
            ForEach(Array(model.grid.cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    dayCell(day, trained: trained.contains(day))
                } else {
                    Color.clear.frame(height: 34)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func dayCell(_ day: LocalDay, trained: Bool) -> some View {
        let selected = model.selectedDay == day
        return Button {
            model.toggle(day)
        } label: {
            Text(String(day.day))
                .font(.callout.monospacedDigit())
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(trained ? Palette.strain.opacity(selected ? 1 : 0.55) : Color.clear, in: Circle())
                .overlay(Circle().stroke(selected ? Color.primary : Color.clear, lineWidth: 1.5))
                .foregroundStyle(trained ? Color.black : Color.primary)
        }
        .buttonStyle(.borderless)
        // Seven columns cannot hold two-digit days at accessibility text sizes, so the day
        // numbers stop growing there. The workouts of the month are listed below at full size.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel("\(day.description), \(trained ? "trained" : "no workout")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
