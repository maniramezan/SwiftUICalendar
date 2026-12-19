import Foundation
import SwiftUI
import Testing

@testable import SwiftUICalendar

@MainActor
@Suite("Folded month swipe")
struct FoldedMonthSwipeTests {
    private let pager = CalendarMetrics.default.pager
    private let width: CGFloat = 390

    private func delta(
        _ dx: CGFloat, dy: CGFloat = 0, predicted: CGFloat? = nil,
        direction: LayoutDirection = .leftToRight, width: CGFloat? = nil,
        canShow: (Int) -> Bool = { _ in true }
    ) -> Int? {
        FoldedMonthSwipe.monthDelta(
            translation: CGSize(width: dx, height: dy),
            predictedEndTranslation: CGSize(width: predicted ?? dx, height: dy),
            layoutDirection: direction, panelWidth: width ?? self.width, pager: pager,
            canShow: canShow)
    }

    @Test("A left swipe shows the next pair and a right swipe the previous one, left to right")
    func leftToRight() {
        #expect(delta(-200) == 1)
        #expect(delta(200) == -1)
        #expect(delta(-40, predicted: -400) == 1)
    }

    @Test("A right-to-left calendar reads the swipe in its own reading order")
    func rightToLeft() {
        #expect(delta(200, direction: .rightToLeft) == 1)
        #expect(delta(-200, direction: .rightToLeft) == -1)
    }

    @Test("Short, vertical, and unmeasured swipes leave the months alone")
    func ignoredSwipes() {
        #expect(delta(-10) == nil)
        #expect(delta(-200, dy: 260) == nil)
        #expect(delta(-200, width: 0) == nil)
    }

    @Test("A swipe never navigates past the first or last allowed month")
    func rangeEdges() {
        #expect(delta(200, canShow: { $0 > 0 }) == nil)
        #expect(delta(-200, canShow: { $0 > 0 }) == 1)
        #expect(delta(-200, canShow: { $0 < 0 }) == nil)
        #expect(delta(200, canShow: { $0 < 0 }) == -1)
    }

    @Test("Range edges come from the model's supported dates", arguments: [-1, 1])
    func modelRangeEdges(edge: Int) throws {
        let pinned = CalendarViewModel.snapshot(identifier: .gregorian)
        var state = pinned.state
        try state.setDateRange(
            edge > 0 ? .onOrBefore(pinned.currentDate) : .onOrAfter(pinned.currentDate))
        let model = CalendarViewModel(state: state)
        let outward = CGFloat(-edge) * 200
        #expect(delta(outward, canShow: { model.monthIdentifier(offset: $0) != nil }) == nil)
        #expect(delta(-outward, canShow: { model.monthIdentifier(offset: $0) != nil }) == -edge)
    }
}
