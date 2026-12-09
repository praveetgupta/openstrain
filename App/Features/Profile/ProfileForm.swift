import CoreModels
import SwiftUI

/// The profile fields, used by onboarding and by Settings → Profile.
struct ProfileForm: View {
    @Binding var draft: ProfileDraft
    /// Show the override fields (maximum and resting heart rate, sleep need).
    var showsOverrides = false

    var body: some View {
        Section {
            Picker("Units", selection: unitsBinding) {
                Text("Metric (kg, cm)").tag(UnitSystem.metric)
                Text("Imperial (lb, in)").tag(UnitSystem.imperial)
            }
            .accessibilityIdentifier("profile.units")
            numberField("Birth year", text: $draft.birthYear, unit: nil, identifier: "profile.birthYear", decimal: false)
            Picker("Sex used in formulas", selection: $draft.sex) {
                Text("Not given").tag(SexForFormulas.unspecified)
                Text("Female").tag(SexForFormulas.female)
                Text("Male").tag(SexForFormulas.male)
            }
            .accessibilityIdentifier("profile.sex")
            numberField("Height", text: $draft.height, unit: draft.heightUnit, identifier: "profile.height")
            numberField("Weight", text: $draft.weight, unit: draft.weightUnit, identifier: "profile.weight")
        } header: {
            Text("About you")
        } footer: {
            Text(
                "All optional. Birth year estimates your maximum heart rate until the app has seen it. Sex selects the coefficients "
                    + "of the training-load formula. Weight is used for bodyweight exercises. Nothing leaves this iPhone."
            )
        }
        if showsOverrides {
            Section {
                numberField("Maximum heart rate", text: $draft.maxHeartRate, unit: "bpm", identifier: "profile.maxHR", decimal: false)
                numberField("Resting heart rate", text: $draft.restingHeartRate, unit: "bpm", identifier: "profile.restingHR", decimal: false)
                numberField("Sleep need", text: $draft.sleepNeedHours, unit: "h", identifier: "profile.sleepNeed")
            } header: {
                Text("Overrides")
            } footer: {
                Text("Leave these empty to let the app work them out from your data. A value here replaces the app's estimate everywhere.")
            }
        }
    }

    private var unitsBinding: Binding<UnitSystem> {
        Binding(get: { draft.units }, set: { draft.switchUnits(to: $0) })
    }

    private func numberField(_ title: String, text: Binding<String>, unit: String?, identifier: String, decimal: Bool = true) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("Not given", text: text)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
            if let unit {
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }
}

/// Settings → Profile.
struct ProfileView: View {
    @Environment(\.appServices) private var services
    @State private var draft = ProfileDraft()
    @State private var saved: ProfileDraft?
    @State private var message: String?
    @State private var isSaving = false

    var body: some View {
        Form {
            ProfileForm(draft: $draft, showsOverrides: true)
            Section {
                Button("Save") { save() }
                    .disabled(isSaving || draft == saved)
                    .accessibilityIdentifier("profile.save")
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("profile.message")
                }
            }
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let profile = (try? await services.profile.profile()) ?? UserProfile()
            draft = ProfileDraft(profile)
            saved = draft
        }
    }

    private func save() {
        switch draft.profile(currentYear: Calendar.current.component(.year, from: Date())) {
        case .failure(let issue):
            message = issue.message
        case .success(let profile):
            isSaving = true
            Task {
                do {
                    try await services.saveProfile(profile)
                    draft = ProfileDraft(profile)
                    saved = draft
                    message = "Saved. Scores were recalculated with your profile."
                } catch {
                    message = "Could not save: \(HealthKitProbeModel.describe(error))"
                }
                isSaving = false
            }
        }
    }
}
