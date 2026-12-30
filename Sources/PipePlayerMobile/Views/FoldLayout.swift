#if os(iOS)
import SwiftUI

/// Where an iPhone Duo folds, from the system's own report of it. Fenced by
/// compiler as well as OS, as the Mac's `Glass.swift` is.
struct Fold: Equatable {
    /// Set while it's part folded.
    var axis: FoldAxis?
    /// Where an upright fold is across the screen, flat or not: the sidebar
    /// ends there.
    var x: CGFloat?

    @MainActor
    init(_ geometry: GeometryProxy) {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            guard let region = geometry.reservedRegions(kind: .division, options: .includeInactive).first else { return }
            let isUpright = region.frame.height > region.frame.width
            if region.isActive { axis = isUpright ? .vertical : .horizontal }
            if isUpright { x = region.frame.midX }
        }
        #endif
    }
}

/// Two halves, either side of the fold when there is one. Without one,
/// `ArrangementView` shows only the first.
struct SplitHalves<First: View, Second: View>: View {
    var layout: PracticeLayout
    @ViewBuilder var first: First
    @ViewBuilder var second: Second

    var body: some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *), layout.followsFold {
            ArrangementView { first } secondary: { second }
                .arrangementViewStyle(SplitArrangementViewStyle().axes(layout.split == .topAndBottom ? .vertical : .horizontal))
        } else {
            stack
        }
        #else
        stack
        #endif
    }

    private var stack: some View {
        let halves = layout.split == .topAndBottom ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return halves {
            first.frame(maxWidth: .infinity, maxHeight: .infinity)
            second.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
#endif
