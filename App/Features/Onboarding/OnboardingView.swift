import CoreModels
import DesignSystem
import SwiftUI
import SyncEngine

/// First launch: what the app is, the profile, and where the data comes from.
struct OnboardingView: View {
    enum Step: Equatable {
        case welcome, profile, data
    }

    @Environment(\.appServices) private var services
    /// Called when onboarding is finished or skipped.
    let onFinish: () -> Void

    @State private var step = Step.welcome
    @State private var draft = ProfileDraft()
    @State private var canConnectHealth = false
    /// Profile id of the wearable chosen on the data step; nil is "something else or nothing".
    @State private var wornDevice: String?
    @State private var isWorking = false
    @State private var progressText: String?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .welcome: welcome
                case .profile: profile
                case .data: data
                }
            }
            .background(Palette.background)
            .task { canConnectHealth = await services.isHealthAvailable() }
        }
        .interactiveDismissDisabled()
    }

    // MARK: Steps

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("OpenStrain").font(.largeTitle.weight(.bold))
                Text("Recovery, strain and sleep from the wearable you already have, and a strength log that knows which muscles you trained.")
                    .font(.title3)
                point("heart.text.square", "Works with Apple Health", "Reads what your Apple Watch, WHOOP or other apps save to Apple Health.")
                point("lock.shield", "Stays on your iPhone", "No account, no cloud. You can export or delete everything.")
                point("function", "Shows its working", "Every score opens to the numbers it was built from.")
                Text(Copy.medicalDisclaimer).font(.footnote).foregroundStyle(Palette.textSecondary)
                Button {
                    step = .profile
                } label: {
                    Text("Get started").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("onboarding.start")
                Button("Try with sample data") { finish { try await services.loadSampleData() } }
                    .frame(maxWidth: .infinity)
                    .disabled(isWorking)
                    .accessibilityIdentifier("onboarding.sampleData")
                status
            }
            .padding()
        }
    }

    private var profile: some View {
        Form {
            ProfileForm(draft: $draft)
            Section {
                Button("Continue") { saveProfile() }
                    .accessibilityIdentifier("onboarding.profileContinue")
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("onboarding.message")
                }
            } footer: {
                Text("You can change these later in Settings → Profile.")
            }
        }
        .navigationTitle("About you")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var data: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Which device do you wear?").font(.title2.weight(.semibold))
                Picker("Device", selection: $wornDevice) {
                    ForEach(AppServices.wearableChoices, id: \.profileID) { choice in
                        Text(choice.name).tag(Optional(choice.profileID))
                    }
                    Text("Other").tag(String?.none)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("onboarding.device")
                Text(AppServices.wearableChoices.first { $0.profileID == wornDevice }?.note
                    ?? "OpenStrain uses whichever source in Apple Health records your sleep. You can choose later in Settings.")
                    .font(.footnote)
                    .foregroundStyle(Palette.textSecondary)
                Text("Where should your data come from?").font(.title2.weight(.semibold))
                if canConnectHealth {
                    choice(
                        "Connect Apple Health",
                        "Reads your last 90 days, then keeps up to date when you open the app. In Apple's sheet turn on all categories.",
                        identifier: "onboarding.connectHealth"
                    ) {
                        finish { try await services.connectAppleHealth(progress: report) }
                    }
                } else {
                    Text("Apple Health is not available in this build or on this device.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                choice(
                    "I will log manually",
                    "Log workouts and the morning check-in yourself. You can connect Apple Health later in Settings.",
                    identifier: "onboarding.manual"
                ) {
                    finish {}
                }
                choice(
                    "Use sample data",
                    "Look around with 120 days of made-up data. It is clearly marked and you can delete it in Settings.",
                    identifier: "onboarding.dataSample"
                ) {
                    finish { try await services.loadSampleData() }
                }
                status
            }
            .padding()
        }
        .navigationTitle("Your data")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Pieces

    @ViewBuilder private var status: some View {
        if isWorking {
            ProgressView(progressText ?? "Working…").frame(maxWidth: .infinity)
        }
        if step != .profile, let message {
            Text(message).font(.footnote).foregroundStyle(Palette.textSecondary).accessibilityIdentifier("onboarding.message")
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title2).frame(width: 32).foregroundStyle(Palette.strain)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Palette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func choice(_ title: String, _ detail: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .accessibilityIdentifier(identifier)
    }

    private var report: @Sendable (SyncEngine.Progress) -> Void {
        { progress in
            Task { @MainActor in
                progressText = "Reading Apple Health: \(progress.completed + 1) of \(progress.total)…"
            }
        }
    }

    // MARK: Actions

    private func saveProfile() {
        switch draft.profile(currentYear: Calendar.current.component(.year, from: Date())) {
        case .failure(let issue):
            message = issue.message
        case .success(let profile):
            message = nil
            Task {
                try? await services.saveProfile(profile)
                step = .data
            }
        }
    }

    /// Runs the chosen way of getting data, then closes onboarding. A failure keeps the screen
    /// open with the reason, so another choice can be made.
    private func finish(_ work: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            do {
                // The device is stored first, so the first sync is already scored for it.
                try await services.profile.setSetting(DailyScorer.wornDeviceSettingKey, to: wornDevice)
                try await work()
                await services.finishOnboarding()
                onFinish()
            } catch {
                message = "That did not work: \(HealthKitProbeModel.describe(error)). You can choose another option."
            }
            isWorking = false
            progressText = nil
        }
    }
}
