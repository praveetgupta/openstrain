import SwiftUI

/// Settings → OpenStrain Pro: status, the paywall and Restore Purchases.
struct ProSection: View {
    @Environment(ProAccess.self) private var pro
    @State private var showsPaywall = false

    var body: some View {
        Section {
            switch pro.mode {
            case .everythingUnlocked:
                Label("Everything is unlocked in this build", systemImage: "lock.open")
                    .accessibilityIdentifier("pro.status.unlockedBuild")
            case .store:
                if pro.isPro {
                    Label("OpenStrain Pro is unlocked", systemImage: "checkmark.seal.fill")
                        .accessibilityIdentifier("pro.status.pro")
                } else {
                    Button("See OpenStrain Pro") { showsPaywall = true }
                        .accessibilityIdentifier("pro.status.free")
                    Button("Restore Purchases") {
                        Task { await pro.restore() }
                    }
                    .disabled(pro.isWorking)
                    if let message = pro.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("OpenStrain Pro")
        } footer: {
            if pro.mode == .everythingUnlocked {
                Text("Purchases are switched off in builds made without the paid Apple Developer Program, so nothing is locked.")
            }
        }
        .sheet(isPresented: $showsPaywall) { PaywallView() }
    }
}
