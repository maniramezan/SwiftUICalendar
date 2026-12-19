import OSLog
import SwiftCommons
import SwiftUI

extension EnvironmentValues {
    /// The active folded swipe's gesture callbacks, `nil` outside a fold.
    ///
    /// Published so a hosted test can drive the same path a recognized swipe takes. Synthesized
    /// mouse events never reach SwiftUI's gestures in the package's test process, which runs no
    /// application event loop.
    @Entry var calendarFoldedMonthSwipe: FoldedMonthSwipeHandlers? = nil
}

/// The callbacks ``HorizontalPagingGesture`` reports a folded swipe through.
struct FoldedMonthSwipeHandlers {
    let changed: (_ translation: CGSize) -> Void
    let ended: (_ translation: CGSize, _ predictedEndTranslation: CGSize) -> Void
}

/// Lets a horizontal swipe move a folded layout's pair of months.
///
/// A fold shows two consecutive months as fixed grids, so neither panel scrolls between months, and
/// overflow days are hidden. Without this a calendar with no header, or a vertical calendar that a
/// fold turned into fixed panels, could only change month through accessibility actions or the
/// keyboard. A swipe on either panel moves the pair one month, in reading order, and the fixed
/// month's fade animates the change.
///
/// It is inactive outside a fold, and while the grid overflows its panel: a sideways swipe then
/// scrolls to the clipped columns instead. It reuses the pager's gesture, thresholds and
/// ``CalendarPagingGuard``, so a swipe never also selects the day it started on.
struct FoldedMonthSwipe: ViewModifier {
    let viewModel: CalendarViewModel
    /// `false` while the grid overflows its panel, or where the panel already pages by itself.
    let isEnabled: Bool
    @Environment(\.calendarHasCompanionMonth) private var hasCompanionMonth
    @Environment(\.calendarIsCompanionPanel) private var isCompanionPanel
    @Environment(\.calendarViewportWidth) private var panelWidth
    @Environment(\.calendarMetrics) private var metrics
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var pagingGuard = CalendarPagingGuard()
    private let logger = Logger.swiftUICalendar(for: Self.self)

    private var isActive: Bool {
        isEnabled && (hasCompanionMonth || isCompanionPanel)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.calendarPagingGuard, isActive ? pagingGuard : nil)
            .environment(
                \.calendarFoldedMonthSwipe,
                isActive ? FoldedMonthSwipeHandlers(changed: dragChanged, ended: dragEnded) : nil
            )
            .modifier(
                HorizontalPagingGesture(
                    isEnabled: isActive, onChanged: dragChanged, onEnded: dragEnded))
    }

    /// The month delta a finished swipe moves the folded pair by, or `nil` to stay put.
    ///
    /// The physical swipe is read in the calendar's reading direction, as the horizontal pager reads
    /// it: in a right-to-left calendar a swipe to the right shows the next months. Where the hinge
    /// sits does not matter; the panels follow reading order on either side of it. A swipe that is
    /// mostly vertical belongs to the panel's scroll view, and a delta whose month falls outside the
    /// supported range is refused.
    ///
    /// - Parameter canShow: Whether the month at the given offset from the visible one exists.
    static func monthDelta(
        translation: CGSize,
        predictedEndTranslation: CGSize,
        layoutDirection: LayoutDirection,
        panelWidth: CGFloat,
        pager: CalendarMetrics.Pager,
        canShow: (Int) -> Bool
    ) -> Int? {
        guard panelWidth > 0, abs(translation.width) > abs(translation.height) else { return nil }
        guard
            let delta = CalendarBodyHorizontalView.resolvedMonthDelta(
                translationWidth: translation.width,
                predictedEndTranslationWidth: predictedEndTranslation.width,
                layoutDirectionMultiplier: layoutDirection == .rightToLeft ? -1 : 1,
                layoutWidth: panelWidth,
                pager: pager),
            canShow(delta)
        else { return nil }
        return delta
    }

    private func dragChanged(_ translation: CGSize) {
        guard abs(translation.width) > abs(translation.height) else { return }
        pagingGuard.recordSwipe()
    }

    private func dragEnded(_ translation: CGSize, predictedEndTranslation: CGSize) {
        pagingGuard.endSwipe()
        guard isActive else { return }
        let model = viewModel
        guard
            let delta = Self.monthDelta(
                translation: translation,
                predictedEndTranslation: predictedEndTranslation,
                layoutDirection: layoutDirection,
                panelWidth: panelWidth ?? 0,
                pager: metrics.pager,
                canShow: { model.monthIdentifier(offset: $0) != nil })
        else {
            logger.debug("Folded swipe ended without changing month")
            return
        }
        let month = model.visibleMonth
        logger.info(
            "Folded swipe moving from month \(month.month), year \(month.year) by \(delta)")
        do {
            try model.updateMonth(byAdding: delta)
        } catch {
            logger.error(
                "Folded swipe failed to change month", error: error,
                context: "month \(month.month), year \(month.year), delta \(delta)")
        }
    }
}
