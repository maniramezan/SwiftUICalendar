import OSLog
import SwiftCommons
import SwiftUI

struct CalendarFixedMonthView: View {
    let viewModel: CalendarViewModel
    let layoutWidth: CGFloat?
    let keyboard: CalendarKeyboardCursor
    /// Reports the month whose grid is on screen, initially and after each fade swaps the grid.
    let onDisplayedMonthChange: (MonthIdentifier) -> Void
    @Environment(\.calendarMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.calendarReducesMotion) private var reduceMotionOverride
    @State private var fade: CalendarMonthFade

    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }
    private let logger = Logger.swiftUICalendar(for: Self.self)

    init(
        viewModel: CalendarViewModel, layoutWidth: CGFloat?, keyboard: CalendarKeyboardCursor,
        onDisplayedMonthChange: @escaping (MonthIdentifier) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.layoutWidth = layoutWidth
        self.keyboard = keyboard
        self.onDisplayedMonthChange = onDisplayedMonthChange
        _fade = State(initialValue: CalendarMonthFade(month: viewModel.visibleMonth))
    }

    var body: some View {
        VStack(spacing: 0) {
            CalendarBodyView(
                monthIdentifier: fade.displayedMonth,
                layoutWidth: layoutWidth, keyboard: keyboard,
                onOverflowSelection: selectOverflowDate,
                showsSelection: fade.phase != .fadingIn
            )
            .id(fade.displayedMonth)
            .opacity(fade.opacity)
            .allowsHitTesting(fade.phase == .idle)
        }
        .onChange(of: viewModel.visibleMonth) { _, month in
            transition(to: month)
        }
        .onChange(of: fade.displayedMonth, initial: true) { _, month in
            onDisplayedMonthChange(month)
        }
        .onDisappear {
            fade.cancel(showing: viewModel.visibleMonth)
        }
    }

    func selectOverflowDate(_ date: Date) {
        guard viewModel.engine.containsDay(date) else { return }
        if viewModel.isExternallyOwned {
            viewModel.select(date, navigating: true)
        } else {
            transition(to: viewModel.engine.month(containing: date), selecting: date)
        }
    }

    private func transition(to month: MonthIdentifier, selecting date: Date? = nil) {
        guard let token = fade.begin(to: month, selecting: date) else { return }
        guard !reduceMotion else {
            logger.debug(
                """
                Swapping to \(month.year, privacy: .public)-\(month.month, privacy: .public) \
                without a fade
                """)
            guard swapMonth(token: token, month: month) else { return }
            fade.finishFadeIn(token, model: viewModel)
            return
        }
        withAnimation(
            .easeOut(duration: metrics.monthFadeOutDuration),
            completionCriteria: .removed
        ) {
            fade.opacity = 0
        } completion: {
            guard swapMonth(token: token, month: month) else { return }
            withAnimation(
                .easeIn(duration: metrics.monthFadeInDuration),
                completionCriteria: .removed
            ) {
                fade.opacity = 1
            } completion: {
                fade.finishFadeIn(token, model: viewModel)
            }
        }
    }

    /// Swaps the displayed month without animating; returns whether the fade should continue.
    ///
    /// A `nil` animation never delivers a `.removed` completion, so the reduced-motion path calls
    /// this directly instead of waiting on one.
    private func swapMonth(token: Int, month: MonthIdentifier) -> Bool {
        do {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            return try withTransaction(transaction) {
                try fade.finishFadeOut(token, model: viewModel)
            }
        } catch {
            logger.error(
                "Failed to navigate during month fade", error: error,
                context: "month \(month.month), year \(month.year)")
            fade.cancel(showing: viewModel.visibleMonth)
            return false
        }
    }
}
