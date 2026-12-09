import SwiftUI

/// An icon and a title for a list row. Unlike `Label`, the title wraps beside the icon at large
/// text sizes instead of under it, where the accessibility audit reports it as clipped.
struct IconRow: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(title)
        }
    }
}

extension View {
    /// Runs `action` after "Delete all data". Screens that hold values read from the database
    /// (a list, today's journal cycle, a workout in progress) drop them and load again here.
    func onDataReset(_ action: @escaping @MainActor () async -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: AppServices.dataDidReset)) { _ in
            Task { await action() }
        }
    }

    /// Runs `action` whenever stored scores may have changed: after a re-score, a sync or an
    /// import. Screens that show scores or anything derived from them reload here.
    func onDataChange(_ action: @escaping @MainActor () async -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: AppServices.dataDidChange)) { _ in
            Task { await action() }
        }
    }

    /// A Pro card as a row of a `List`: the card brings its own background.
    func proCardRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
    }
}
