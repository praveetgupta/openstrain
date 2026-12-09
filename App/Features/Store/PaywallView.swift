import DesignSystem
import SwiftUI

/// The one-time purchase: what Pro adds, the price, Buy and Restore.
struct PaywallView: View {
    @Environment(ProAccess.self) private var pro
    @Environment(\.dismiss) private var dismiss
    /// The feature the user tried to open, listed first.
    var highlighted: ProFeature?

    private var features: [ProFeature] {
        ProFeature.allCases.sorted { ($0 == highlighted ? 0 : 1) < ($1 == highlighted ? 0 : 1) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("OpenStrain Pro").font(.largeTitle.weight(.bold))
                    Text("One payment. No subscription. Yours on every device with your Apple ID.")
                        .foregroundStyle(Palette.textSecondary)
                    ForEach(features) { feature in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: feature.symbol).frame(width: 28).foregroundStyle(Palette.strain)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title).font(.headline)
                                Text(feature.detail).font(.subheadline).foregroundStyle(Palette.textSecondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if pro.isPro {
                        Label("Pro is unlocked. Thank you.", systemImage: "checkmark.seal.fill")
                            .font(.headline)
                            .accessibilityIdentifier("paywall.unlocked")
                    } else {
                        Button {
                            Task { await pro.purchase() }
                        } label: {
                            Text(pro.product.map { "Unlock for \($0.displayPrice)" } ?? "Unlock OpenStrain Pro")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(pro.isWorking)
                        .accessibilityIdentifier("paywall.buy")
                        Button("Restore Purchases") {
                            Task { await pro.restore() }
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(pro.isWorking)
                        .accessibilityIdentifier("paywall.restore")
                    }
                    if pro.isWorking { ProgressView().frame(maxWidth: .infinity) }
                    if let message = pro.message {
                        Text(message).font(.footnote).foregroundStyle(Palette.textSecondary)
                    }
                    Text("The free app keeps Today's scores, workout logging, 30 days of history and deleting your data. " + Copy.medicalDisclaimer)
                        .font(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .padding()
            }
            .background(Palette.background)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task { await pro.load() }
        }
    }
}

/// Shown in place of a Pro feature while it is locked.
struct ProLockedCard: View {
    let feature: ProFeature
    @State private var showsPaywall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(feature.title, systemImage: "lock.fill").font(.headline)
            Text(feature.detail).font(.subheadline).foregroundStyle(Palette.textSecondary)
            Button("See OpenStrain Pro") { showsPaywall = true }
                .accessibilityIdentifier("pro.locked.\(feature.rawValue)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
        .sheet(isPresented: $showsPaywall) { PaywallView(highlighted: feature) }
    }
}

private struct ProGate: ViewModifier {
    @Environment(ProAccess.self) private var pro
    let feature: ProFeature

    func body(content: Content) -> some View {
        if pro.isUnlocked(feature) {
            content
        } else {
            ProLockedCard(feature: feature)
        }
    }
}

extension View {
    /// Shows the view only when the feature is unlocked; otherwise a card that opens the paywall.
    func proGated(_ feature: ProFeature) -> some View {
        modifier(ProGate(feature: feature))
    }
}
