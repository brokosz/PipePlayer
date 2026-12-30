import CoreGraphics

/// Which way the fold runs across the screen.
package enum FoldAxis: Equatable { case horizontal, vertical }

/// What goes where in a given space. Worked out from the size and the fold,
/// never the device or its orientation, so a split screen or a Duo being
/// opened mid-tune is only another size.
package struct PracticeLayout: Equatable {
    package enum Split: Equatable { case none, topAndBottom, sideBySide }

    package var showsSidebar: Bool
    /// Whether there's room for one, shown or not.
    package var canShowSidebar: Bool
    /// How the tune and the controls share the practice screen.
    package var split: Split
    /// The set's tunes on the practice screen itself, rather than behind the
    /// "Tune 2 of 3" button.
    package var showsInlineSetList: Bool
    /// The split is either side of a real fold, not just a wide screen.
    package var followsFold = false

    /// `size` is the whole window's. `fold` is nil when it's flat or absent.
    package static func forSpace(_ size: CGSize, fold: FoldAxis?, sidebarHidden: Bool) -> PracticeLayout {
        let canShowSidebar = size.width >= 700 && size.height >= 500 && fold != .horizontal
        let showsSidebar = canShowSidebar && !sidebarHidden
        let split: Split
        switch fold {
        case .horizontal: split = .topAndBottom
        case .vertical: split = showsSidebar ? .none : .sideBySide
        case nil: split = size.height < 500 && size.width > size.height ? .sideBySide : .none
        }
        return PracticeLayout(
            showsSidebar: showsSidebar, canShowSidebar: canShowSidebar, split: split,
            showsInlineSetList: !canShowSidebar && split == .none && size.height >= 760,
            followsFold: fold != nil && split != .none
        )
    }
}
