import CoreGraphics
import Testing
@testable import PipePlayerMobile

struct PracticeLayoutTests {
    private func layout(_ width: Double, _ height: Double, fold: FoldAxis? = nil, hidden: Bool = false) -> PracticeLayout {
        .forSpace(CGSize(width: width, height: height), fold: fold, sidebarHidden: hidden)
    }

    @Test func iPhoneUpright() {
        #expect(layout(402, 874) == PracticeLayout(showsSidebar: false, canShowSidebar: false, split: .none, showsInlineSetList: true))
    }

    @Test func iPhoneOnItsSide() {
        #expect(layout(874, 402) == PracticeLayout(showsSidebar: false, canShowSidebar: false, split: .sideBySide, showsInlineSetList: false))
    }

    /// The system's own fold layout drops the second half, controls and all,
    /// on a screen that doesn't fold.
    @Test func onlyAFoldIsLaidOutAroundOne() {
        #expect(!layout(874, 402).followsFold)
        #expect(!layout(402, 874).followsFold)
        #expect(layout(951, 669, fold: .vertical, hidden: true).followsFold)
        #expect(layout(669, 951, fold: .horizontal).followsFold)
    }

    @Test func duoClosedIsTooShortForTheList() {
        #expect(layout(466, 678) == PracticeLayout(showsSidebar: false, canShowSidebar: false, split: .none, showsInlineSetList: false))
    }

    @Test func duoStoodLikeALaptop() {
        #expect(layout(669, 951, fold: .horizontal).split == .topAndBottom)
        #expect(!layout(669, 951, fold: .horizontal).showsInlineSetList)
        // Wide enough for a sidebar, but it would cross the fold.
        #expect(layout(951, 669, fold: .horizontal) == PracticeLayout(showsSidebar: false, canShowSidebar: false, split: .topAndBottom, showsInlineSetList: false, followsFold: true))
    }

    @Test func duoHeldLikeABook() {
        // The sidebar takes one side; hidden, the tune and controls take one each.
        #expect(layout(951, 669, fold: .vertical).showsSidebar)
        #expect(layout(951, 669, fold: .vertical).split == .none)
        #expect(layout(951, 669, fold: .vertical, hidden: true).split == .sideBySide)
        #expect(layout(951, 669, fold: .vertical, hidden: true).canShowSidebar)
    }

    @Test(arguments: [(951.0, 669.0), (1032, 1376), (1376, 1032), (744, 1133)])
    func duoOpenAndIPadHaveASidebarThatHides(width: Double, height: Double) {
        #expect(layout(width, height) == PracticeLayout(showsSidebar: true, canShowSidebar: true, split: .none, showsInlineSetList: false))
        // Hidden, the list is behind the button, not squeezed in.
        #expect(layout(width, height, hidden: true) == PracticeLayout(showsSidebar: false, canShowSidebar: true, split: .none, showsInlineSetList: false))
    }

    @Test func iPadInANarrowSplitIsLikeAnIPhone() {
        #expect(layout(507, 1032) == layout(402, 874))
    }
}
