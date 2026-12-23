import SwiftUI

/// The row of tabs at the top of a screen. `shown` picks which of `tabs` this screen offers.
struct SegmentBar<Badge: View>: View {
    let tabs: [(label: String, icon: String)]
    let shown: [Int]
    @Binding var selection: Int
    @ViewBuilder let badge: (Int) -> Badge

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(shown, id: \.self) { i in
                        Button { selection = i } label: {
                            VStack(spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: tabs[i].icon).font(.caption2)
                                    Text(tabs[i].label)
                                        .font(.subheadline.weight(selection == i ? .semibold : .regular))
                                    badge(i)
                                }
                                .foregroundStyle(selection == i ? .primary : .secondary)
                                .padding(.horizontal, 14).padding(.vertical, 11)

                                RoundedRectangle(cornerRadius: 2)
                                    .fill(selection == i ? Color.accentColor : Color.clear)
                                    .frame(height: 3)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection == i ? .isSelected : [])
                        .id(i)
                    }
                }
                .padding(.horizontal, 12)
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: selection)
            }
            .onChange(of: selection) { _, new in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                    proxy.scrollTo(new, anchor: .center)
                }
            }
        }
        .padding(.vertical, 2)
        .background(.bar)
    }
}

extension SegmentBar where Badge == EmptyView {
    init(tabs: [(label: String, icon: String)], shown: [Int], selection: Binding<Int>) {
        self.init(tabs: tabs, shown: shown, selection: selection) { _ in EmptyView() }
    }
}

extension Array where Element == Int {
    /// The tab `offset` places along from `current`, if there is one.
    func neighbour(of current: Int, _ offset: Int) -> Int? {
        guard let i = firstIndex(of: current), indices.contains(i + offset) else { return nil }
        return self[i + offset]
    }
}
