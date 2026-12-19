#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing

@testable import SwiftUICalendar

@MainActor
@Suite("Today vertical reveal in a short host", .serialized)
struct CalendarTodayVerticalRevealTests {
    /// Tall enough that six weeks overflow the host vertically, narrow enough that no column does.
    private static let size = CGSize(width: 900, height: 300)
    private static let dayMinimum = CGSize(width: 100, height: 100)

    @Test(
        "Today scrolls its row into the fixed surface after manual scrolling and month navigation",
        arguments: [CalendarConfiguration.ScrollMode.none, .horizontal],
        [Calendar.Identifier.gregorian, .persian])
    func todayRevealsRowBelowTheFold(
        mode: CalendarConfiguration.ScrollMode, identifier: Calendar.Identifier
    ) throws {
        let size = Self.size
        let now = Date()
        let model = CalendarViewModel.test(identifier: identifier, selection: .single(now))
        let calendar = model.engine.calendar
        let today = calendar.startOfDay(for: now)
        let frames = MeasuredDayFrames(month: model.visibleMonth, calendar: calendar)
        frames.forgetsDisappearedDays = true
        let theme = Theme()
        theme.day.setDayContent(
            minimumSize: { _ in Self.dayMinimum },
            { MeasuringDayView(context: $0, frames: frames) })
        let hosted = hostView(
            CalendarView(model: model, theme: theme, configuration: .init(scrollMode: mode))
                .environment(\.calendarReducesMotion, true)
                .environment(
                    \.layoutDirection, identifier == .persian ? .rightToLeft : .leftToRight),
            size: size)
        defer { hosted.window.contentView = nil }
        #expect(waitForStableRender(hosted.hosting))
        expectNonBlankRender(hosted.hosting, size: size, "\(mode) \(identifier)")
        let rows = try #require(
            scrollViews(in: hosted.hosting).first { scroll in
                guard let document = scroll.documentView else { return false }
                return document.frame.height > scroll.contentView.bounds.height
            })

        for _ in 0..<2 {
            try hide(today, in: rows, of: hosted.hosting, frames: frames)
            model.goToToday()
            #expect(waitForStableRender(hosted.hosting))
            try expectRevealed(today, in: rows, of: hosted.hosting, frames: frames, "\(mode)")
            #expect(calendar.isDate(model.currentDate, inSameDayAs: now))
        }

        let previous = try #require(calendar.date(byAdding: .month, value: -8, to: now))
        try model.navigate(to: previous)
        #expect(
            waitForStableRender(hosted.hosting) { frames.inMonth[today] == nil },
            "\(mode): today's month is still on screen")
        // Back at the top, today's mid- or late-month row starts below the fold when it returns.
        rows.contentView.scroll(to: CGPoint(x: rows.contentView.bounds.minX, y: 0))
        rows.reflectScrolledClipView(rows.contentView)
        #expect(waitForStableRender(hosted.hosting))

        model.goToToday()
        #expect(waitForStableRender(hosted.hosting))
        try expectRevealed(
            today, in: rows, of: hosted.hosting, frames: frames, "\(mode) after -8 months")
        #expect(calendar.isDate(model.currentDate, inSameDayAs: now))
    }

    // MARK: - Helpers

    /// Scrolls `rows` to whichever end puts `day` outside its clip.
    ///
    /// The grid is lazy, so a row outside the clip is never realized: a missing frame means the day
    /// is already hidden.
    private func hide(
        _ day: Date, in rows: NSScrollView, of hosting: NSView, frames: MeasuredDayFrames
    ) throws {
        guard let frame = frames.inMonth[day] else { return }
        let document = try #require(rows.documentView)
        let clip = visibleRect(of: rows, in: hosting)
        let dayInDocument = frame.midY - clip.minY + rows.contentView.bounds.minY
        let bottom = max(0, document.frame.height - rows.contentView.bounds.height)
        let offset = dayInDocument < document.frame.height / 2 ? bottom : 0
        rows.contentView.scroll(to: CGPoint(x: rows.contentView.bounds.minX, y: offset))
        rows.reflectScrolledClipView(rows.contentView)
        #expect(waitForStableRender(hosting))
        guard let hidden = frames.inMonth[day] else { return }
        let hiddenClip = visibleRect(of: rows, in: hosting)
        try #require(
            hidden.maxY <= hiddenClip.minY || hidden.minY >= hiddenClip.maxY,
            "today at \(hidden) is still inside the clip \(hiddenClip)")
    }

    private func expectRevealed(
        _ day: Date, in rows: NSScrollView, of hosting: NSView, frames: MeasuredDayFrames,
        _ context: String
    ) throws {
        waitForStableRender(hosting) {
            guard let frame = frames.inMonth[day] else { return false }
            let clip = visibleRect(of: rows, in: hosting)
            return frame.minY >= clip.minY - 1 && frame.maxY <= clip.maxY + 1
        }
        let revealed = try #require(frames.inMonth[day], "\(context): today was never laid out")
        let clip = visibleRect(of: rows, in: hosting)
        #expect(
            revealed.minY >= clip.minY - 1 && revealed.maxY <= clip.maxY + 1,
            "\(context): today at \(revealed) is outside the clip \(clip)")
    }

    private func visibleRect(of scroll: NSScrollView, in hosting: NSView) -> CGRect {
        scroll.contentView.convert(scroll.contentView.bounds, to: hosting)
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        let current = (view as? NSScrollView).map { [$0] } ?? []
        return current + view.subviews.flatMap { scrollViews(in: $0) }
    }
}
#endif
