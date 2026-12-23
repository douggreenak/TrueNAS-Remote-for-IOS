import SwiftUI

/// An icon and a few words inside a row: a badge, a temperature, a schedule.
///
/// In a list, `Label` reserves a column for its icon and moves the row's divider to
/// line up with its text. That suits a row's title and nothing smaller.
struct InlineLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Closes the empty band above a list whose first section has no header.
    func tightTop() -> some View {
        contentMargins(.top, 12, for: .scrollContent)
    }
}
