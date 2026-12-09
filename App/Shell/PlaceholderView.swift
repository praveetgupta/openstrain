import DesignSystem
import SwiftUI

/// Stand-in for a screen that a later milestone delivers.
struct PlaceholderView: View {
    let title: String
    let systemImage: String
    let milestone: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text("Arrives with milestone \(milestone).")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
    }
}

#Preview {
    PlaceholderView(title: "Today", systemImage: "gauge.with.dots.needle.67percent", milestone: "M6")
}
