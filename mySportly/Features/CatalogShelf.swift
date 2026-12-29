import SwiftUI

/// Give mouse users a way to page through a shelf without a horizontal swipe.
struct CatalogShelf<Header: View, Content: View>: View {
    let title: String
    let spacing: CGFloat
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    #if os(macOS)
    @State private var position = ScrollPosition()
    @State private var scroll = ShelfScroll()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                header.font(.headline).accessibilityAddTraits(.isHeader)
                #if os(macOS)
                Spacer()
                if scroll.previous || scroll.next {
                    Button("Previous in \(title)", systemImage: "chevron.left") { page(-1) }
                        .disabled(!scroll.previous)
                        .help("Previous in \(title)")
                        .accessibilityIdentifier("previous-\(title)")
                    Button("More in \(title)", systemImage: "chevron.right") { page(1) }
                        .disabled(!scroll.next)
                        .help("More in \(title)")
                        .accessibilityIdentifier("next-\(title)")
                }
                #endif
            }
            #if os(macOS)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .frame(minHeight: 22)
            #endif
            .padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: spacing) { content }
                    .scrollTargetLayout()
                    .padding(.horizontal)
            }
            #if os(macOS)
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
                scroll.update(geometry)
            }
            #else
            .scrollIndicators(.hidden)
            #endif
            .scrollTargetBehavior(.viewAligned)
        }
    }

    #if os(macOS)
    private func page(_ direction: CGFloat) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
            position.scrollTo(x: scroll.target(direction))
        }
    }
    #endif
}

#if os(macOS)
/// Only redraw the header at the ends of the shelf, not on every scroll event.
@Observable final class ShelfScroll {
    private(set) var previous = false
    private(set) var next = false
    @ObservationIgnored private var width: CGFloat = 0
    @ObservationIgnored private var offset: CGFloat = 0
    @ObservationIgnored private var maximum: CGFloat = 0

    func update(_ geometry: ScrollGeometry) {
        width = geometry.containerSize.width
        maximum = max(0, geometry.contentSize.width - width)
        // In a split view the first card starts at minus the sidebar inset.
        let origin = geometry.contentOffset.x + geometry.contentInsets.leading
        offset = min(max(0, origin), maximum)
        previous = offset > 1
        next = offset + 1 < maximum
    }

    func target(_ direction: CGFloat) -> CGFloat {
        min(maximum, max(0, offset + direction * width * 0.9))
    }
}
#endif
