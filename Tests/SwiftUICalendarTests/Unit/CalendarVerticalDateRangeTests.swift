#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import SwiftUICalendar

/// A controlled (externally owned) vertical calendar must follow `CalendarState.setDateRange`.
///
/// Changing the range leaves the current date where it is, so nothing else rebuilds the realized
/// month rows: without following the range itself, an expanded range still ends at the old month
/// and a contracted one keeps months scrollable that can no longer be navigated to.
@MainActor
@Suite("Vertical calendar date range changes", .serialized)
struct CalendarVerticalDateRangeTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let size = CGSize(width: 390, height: 620)

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    @MainActor
    private struct Harness {
        let model: CalendarViewModel
        let frames: MeasuredDayFrames
        let hosted: (window: NSWindow, hosting: NSHostingView<CalendarView>)

        var scrollView: NSScrollView? {
            scrollViews(in: hosted.hosting).max {
                ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
            }
        }

        var documentHeight: CGFloat {
            scrollView?.documentView?.frame.height ?? 0
        }

        @discardableResult
        func setDateRange(_ range: ClosedRange<Date>) throws -> Bool {
            var next = model.state
            try next.setDateRange(range)
            model.sync(state: next, onAction: { _ in })
            return waitForStableRender(hosted.hosting)
        }

        private func scrollViews(in view: NSView) -> [NSScrollView] {
            let current = (view as? NSScrollView).map { [$0] } ?? []
            return current + view.subviews.flatMap(scrollViews(in:))
        }
    }

    private func host(current: Date, range: ClosedRange<Date>) throws -> Harness {
        let model = CalendarViewModel(
            state: try CalendarState(
                calendar: calendar, currentDate: current, selection: .single(nil),
                dateRange: range),
            onAction: { _ in })
        let frames = MeasuredDayFrames(
            month: MonthIdentifier(month: 6, year: 2025), calendar: calendar)
        let theme = Theme()
        theme.day.setDayContent { MeasuringDayView(context: $0, frames: frames) }
        let hosted = hostView(
            CalendarView(model: model, theme: theme, configuration: .init(scrollMode: .vertical)),
            size: size)
        #expect(waitForStableRender(hosted.hosting))
        expectNonBlankRender(hosted.hosting, size: size, "initial vertical calendar")
        return Harness(model: model, frames: frames, hosted: hosted)
    }

    @Test("expanding the upper bound grows the scrollable months")
    func upperExpansionGrowsDocument() throws {
        let harness = try host(
            current: try date(2025, 6, 12), range: try date(2025, 6, 1)...date(2025, 8, 31))
        defer { harness.hosted.window.contentView = nil }
        let before = harness.documentHeight
        #expect(before > 0)

        try harness.setDateRange(try date(2025, 6, 1)...date(2025, 12, 31))

        #expect(
            harness.documentHeight > before,
            "Expanded range kept the old document height \(before)")
        #expect(harness.model.visibleMonth == MonthIdentifier(month: 6, year: 2025))
    }

    @Test("contracting the range shrinks the scrollable months")
    func contractionShrinksDocument() throws {
        let harness = try host(
            current: try date(2025, 6, 12), range: try date(2025, 6, 1)...date(2025, 12, 31))
        defer { harness.hosted.window.contentView = nil }
        let before = harness.documentHeight
        #expect(before > 0)

        try harness.setDateRange(try date(2025, 6, 1)...date(2025, 8, 31))

        #expect(
            harness.documentHeight < before,
            "Contracted range kept unsupported months scrollable (\(before))")
    }

    @Test("expanding the lower bound keeps the current month at the top")
    func lowerExpansionKeepsCurrentMonth() throws {
        let harness = try host(
            current: try date(2025, 6, 12), range: try date(2025, 6, 1)...date(2025, 8, 31))
        defer { harness.hosted.window.contentView = nil }
        let before = harness.documentHeight

        try harness.setDateRange(try date(2025, 1, 1)...date(2025, 8, 31))

        #expect(harness.documentHeight > before)
        #expect(harness.model.visibleMonth == MonthIdentifier(month: 6, year: 2025))
        let first = try #require(harness.frames.inMonth[try date(2025, 6, 1)])
        #expect(
            CGRect(origin: .zero, size: size).contains(first),
            "Prepending months pushed the current month out of the viewport: \(first)")
        #expect(
            first.minY < size.height / 2,
            "The current month no longer starts at the top of the list: \(first)")
    }

    @Test("a range change within the same months leaves the list where it is")
    func unchangedMonthsDoNotReset() throws {
        let harness = try host(
            current: try date(2025, 6, 12), range: try date(2025, 6, 1)...date(2025, 8, 31))
        defer { harness.hosted.window.contentView = nil }
        let scroll = try #require(harness.scrollView)
        let scrolled = NSPoint(x: 0, y: size.height / 2)
        scroll.contentView.scroll(to: scrolled)
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(waitForStableRender(harness.hosted.hosting))
        let resting = scroll.contentView.bounds.origin.y
        #expect(resting > 0, "The test scroll did not move the list")
        let height = harness.documentHeight

        try harness.setDateRange(try date(2025, 6, 1)...date(2025, 8, 15))

        #expect(harness.documentHeight == height)
        #expect(
            scroll.contentView.bounds.origin.y == resting,
            "An unchanged month window was reset and scrolled back to its anchor")
    }
}
#endif
