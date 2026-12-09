import CoreModels
import DesignSystem
import SwiftUI

/// Root of the Journal tab. The navigation shell creates it without arguments.
struct JournalRootView: View {
    @Environment(\.appServices) private var services

    var body: some View {
        JournalView(store: LiveJournalStore(database: services.database))
    }
}

struct JournalView: View {
    @State private var model: JournalModel
    @State private var newBehaviour = ""

    init(store: any JournalStore) {
        _model = State(initialValue: JournalModel(store: store))
    }

    var body: some View {
        List {
            if let message = model.errorMessage {
                Section { Text(message).foregroundStyle(.red) }
            }
            Section {
                ScaleRow(title: JournalDefaults.readiness.text, low: "Drained", high: "Great", value: model.readiness) {
                    await model.answer(JournalDefaults.readiness, Double($0))
                }
                .accessibilityIdentifier("journal.readiness")
                ScaleRow(title: JournalDefaults.soreness.text, low: "Not at all", high: "Very", value: model.soreness) {
                    await model.answer(JournalDefaults.soreness, Double($0))
                }
                .accessibilityIdentifier("journal.soreness")
            } header: {
                Text("Morning check-in")
            } footer: {
                Text("1 to 5. Your answers are kept with today and included in your data export.")
            }
            Section {
                ForEach(model.behaviours) { question in
                    Toggle(question.text, isOn: Binding(
                        get: { (model.answers[question.id] ?? 0) >= 0.5 },
                        set: { isOn in Task { await model.answer(question, isOn ? 1 : 0) } }
                    ))
                    .swipeActions {
                        Button("Delete", role: .destructive) { Task { await model.deleteBehaviour(question) } }
                    }
                }
                HStack {
                    TextField("Add your own", text: $newBehaviour)
                        .submitLabel(.done)
                        .onSubmit(addBehaviour)
                        .accessibilityIdentifier("journal.newBehaviour")
                    Button("Add", action: addBehaviour)
                        .disabled(newBehaviour.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Yesterday")
            } footer: {
                Text("Switch on what applied yesterday. Leaving a switch off counts as no once you have answered anything today.")
            }
            impactSection
        }
        .navigationTitle("Journal")
        .task { await model.reload() }
        .onDataReset { model.reset() }
    }

    private var impactSection: some View {
        Section {
            if model.impacts.isEmpty {
                Text(model.behavioursNeedingMoreDays > 0
                    ? "Nothing to show yet. A behaviour needs at least 5 days with it and 5 days without it, each with a Recovery score."
                    : "None of your behaviours goes together with a clearly different Recovery so far.")
                    .font(.callout)
                    .foregroundStyle(Palette.textSecondary)
            }
            ForEach(model.impacts) { impact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(impact.question.text)
                    Text(Self.describe(impact.result))
                        .font(.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        } header: {
            Text("What goes with your Recovery")
        } footer: {
            Text("From your last 90 days. This is an association in your own data, not a cause.")
        }
    }

    private func addBehaviour() {
        let text = newBehaviour
        newBehaviour = ""
        Task { await model.addBehaviour(named: text) }
    }

    static func describe(_ result: JournalImpact.Result) -> String {
        let points = Int(abs(result.difference).rounded())
        let direction = result.difference < 0 ? "lower" : "higher"
        return "Recovery was \(points) points \(direction) after days with it "
            + "(\(result.yesDays) days with, \(result.noDays) without)."
    }
}

/// A 1-to-5 choice with labelled ends.
private struct ScaleRow: View {
    let title: String
    let low: String
    let high: String
    let value: Int?
    let onChange: (Int) async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { step in
                    Button {
                        Task { await onChange(step) }
                    } label: {
                        Text(String(step))
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(value == step ? Palette.strain : Palette.surface, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(value == step ? Color.black : Color.primary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(title) \(step) of 5")
                    .accessibilityAddTraits(value == step ? .isSelected : [])
                }
            }
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(.caption)
            .foregroundStyle(Palette.textSecondary)
        }
        .padding(.vertical, 4)
    }
}
