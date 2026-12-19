import OSLog
import SwiftCommons
import SwiftUI
import SwiftUICalendarAccessibility

/// A configurable SwiftUI calendar view with calendar-system aware layout, selection, and theming.
///
/// `CalendarView` is the package entry point. Create a `CalendarViewModel`, optionally customize
/// `Theme` and `Typography`, then embed the view anywhere SwiftUI content is accepted.
///
/// ```swift
/// struct BookingScreen: View {
///     @State private var calendar = CalendarViewModel(
///         calendarIdentifier: .gregorian,
///         selection: .range(nil, nil)
///     )
///
///     var body: some View {
///         CalendarView(model: calendar)
///             .frame(minHeight: 420)
///     }
/// }
/// ```
public struct CalendarView: View {
    private enum Source {
        case owned(CalendarViewModel)
        case external(state: CalendarState, onAction: (CalendarAction) -> Void)
    }

    private let source: Source
    private let theme: Theme
    private let typography: Typography
    private let configuration: CalendarConfiguration
    // Persists the projection built for `.external` across re-renders (e.g. every TCA store
    // mutation) instead of the `init(state:onAction:)` below constructing a fresh one each time.
    // See `CalendarViewModel.sync(state:onAction:)` for why replacing the instance every render
    // would defeat `@Observable`'s per-property diffing for every downstream view.
    @State private var externalViewModel: CalendarViewModel?
    @State private var keyboard = CalendarKeyboardCursor()
    @FocusState private var isKeyboardFocused: Bool
    private let logger = Logger.swiftUICalendar(for: CalendarView.self)

    private var viewModel: CalendarViewModel {
        switch source {
        case .owned(let model):
            return model
        case .external(let state, let onAction):
            let model = externalViewModel ?? CalendarViewModel(state: state, onAction: onAction)
            model.sync(state: state, onAction: onAction)
            return model
        }
    }

    /// Creates a calendar view with the supplied model, theme, and typography.
    ///
    /// Use the default theme for a fixed one-month calendar, or pass a customized theme for
    /// alternate day cells and color changes. Pass a configuration for presentation behavior.
    ///
    /// - Parameters:
    ///   - model: The calendar view model that drives selection and navigation.
    ///   - theme: Visual configuration for day rendering and behavior.
    ///   - typography: Fonts and scaling settings for calendar text.
    ///   - configuration: Immutable scrolling, header, and year-selection behavior.
    ///
    /// ```swift
    /// let theme = Theme()
    /// let configuration = CalendarConfiguration(scrollMode: .horizontal)
    /// theme.day.selectedBackgroundColor = .purple
    ///
    /// CalendarView(
    ///     model: CalendarViewModel(calendarIdentifier: .persian),
    ///     theme: theme,
    ///     typography: .default,
    ///     configuration: configuration
    /// )
    /// ```
    public init(
        model: CalendarViewModel,
        theme: Theme = .default,
        typography: Typography = .default,
        configuration: CalendarConfiguration = CalendarConfiguration()
    ) {
        self.source = .owned(model)
        self.theme = theme
        self.typography = typography
        self.configuration = configuration
    }

    /// Renders externally owned state and forwards interactions to its owner.
    /// The view never changes this state or maintains a synchronized mutable copy.
    public init(
        state: CalendarState,
        theme: Theme = .default,
        typography: Typography = .default,
        configuration: CalendarConfiguration = CalendarConfiguration(),
        onAction: @escaping (CalendarAction) -> Void
    ) {
        self.source = .external(state: state, onAction: onAction)
        self.theme = theme
        self.typography = typography
        self.configuration = configuration
        self._externalViewModel = State(
            initialValue: CalendarViewModel(state: state, onAction: onAction))
    }

    /// The SwiftUI body for the calendar view.
    ///
    /// You normally do not call this property directly. SwiftUI evaluates it as part of the
    /// standard `View` lifecycle.
    public var body: some View {
        // Resolved once: for externally owned state every read of `viewModel` re-syncs the projection.
        let model = viewModel
        CalendarViewport(model: model, keyboard: keyboard) { allowsPaging in
            CalendarSurface(
                viewModel: model, configuration: configuration,
                allowsPaging: allowsPaging, keyboard: keyboard)
        }
        // Not focusable at all when the host declined every shortcut, so the calendar stops
        // being a tab stop it would do nothing with.
        .focusable(!configuration.keyboardNavigation.isEmpty, interactions: .edit)
        .focused($isKeyboardFocused)
        .onChange(of: isKeyboardFocused) { _, focused in
            logger.debug("Keyboard focus \(focused ? "gained" : "lost", privacy: .public)")
            keyboard.isActive = focused
            if focused {
                if let tapped = keyboard.takePendingFocusDate() {
                    keyboard.date = tapped
                } else {
                    keyboard.follow(model.currentDate, calendar: model.engine.calendar)
                }
            }
        }
        .onChange(of: keyboard.focusRequest) { _, _ in
            guard !configuration.keyboardNavigation.isEmpty else { return }
            logger.debug("Keyboard focus requested by a tapped day")
            if isKeyboardFocused, let tapped = keyboard.takePendingFocusDate() {
                keyboard.date = tapped
            } else {
                isKeyboardFocused = true
            }
        }
        .onChange(of: model.currentDate) { _, date in
            // `follow`, not a scroll request: this also fires when a settled scroll navigates the
            // model, and asking the scroll container to move would fight the user's own gesture.
            guard keyboard.isActive else { return }
            keyboard.follow(date, calendar: model.engine.calendar)
        }
        .onKeyPress(phases: [.down, .repeat]) { press in
            keyboard.hasSeenKeyInput = true
            let result = handleKeyPress(press)
            // Key codes, not characters: the log never carries text a person typed.
            let key = press.key.character.unicodeScalars
                .map { String($0.value, radix: 16) }.joined()
            let outcome = result == .handled ? "handled" : "ignored"
            logger.debug(
                "Key \(key, privacy: .public) modifiers \(press.modifiers.rawValue) → \(outcome, privacy: .public)"
            )
            return result
        }
        .modifier(CalendarAccessibility())
        .modifier(CalendarContentSizing())
        .environment(model)
        .environment(theme)
        .environment(typography)
        .environment(\.calendarConfiguration, configuration)
        .environment(\.locale, model.locale)
        .environment(\.layoutDirection, model.layoutDirection)
        .resolveCalendarMetrics()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Keyboard Input

    /// Routes a key press to the cursor, consuming it only when the calendar acted on it.
    ///
    /// A refused shortcut returns `.ignored` rather than `.handled`: swallowing `⌘T` at the edge of
    /// the date range, or an arrow key at the first available day, would stop the host app and the
    /// system from seeing a key the calendar did nothing with.
    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        let shortcuts = configuration.keyboardNavigation
        guard isKeyboardFocused, !shortcuts.isEmpty else { return .ignored }
        let modifiers = CalendarKeyboardCursor.meaningfulModifiers(press.modifiers)
        do {
            if shortcuts.contains(.arrows), modifiers.isEmpty,
                let days = CalendarKeyboardCursor.dayOffset(
                    for: press.key, direction: viewModel.layoutDirection)
            {
                return try keyboard.move(days: days, model: viewModel) ? .handled : .ignored
            }
            if shortcuts.contains(.arrows), modifiers.isEmpty,
                press.key == .return || press.key == .space
            {
                // Selection fires once per physical press; a held key must not re-select.
                guard press.phase == .down else { return .handled }
                return keyboard.select(model: viewModel) ? .handled : .ignored
            }
            if shortcuts.contains(.today), modifiers == .command, press.key == "t" {
                return keyboard.goToToday(model: viewModel) ? .handled : .ignored
            }
            if shortcuts.contains(.monthShortcuts), modifiers == .command,
                let months = CalendarKeyboardCursor.monthOffset(
                    for: press.key, direction: viewModel.layoutDirection)
            {
                return try keyboard.moveMonths(months, model: viewModel) ? .handled : .ignored
            }
        } catch {
            logger.error(
                "Keyboard navigation failed", error: error, context: "calendar keyboard navigation")
            return .ignored
        }
        return .ignored
    }
}

private struct CalendarSurface: View {
    let viewModel: CalendarViewModel
    let configuration: CalendarConfiguration
    let allowsPaging: Bool
    let keyboard: CalendarKeyboardCursor
    @Environment(\.calendarMetrics) private var metrics
    @Environment(\.calendarHasCompanionMonth) private var hasCompanionMonth
    @State private var headerHeight: CGFloat = 0

    var body: some View {
        if configuration.scrollMode != .vertical || hasCompanionMonth {
            CalendarFixedSurface(
                viewModel: viewModel, configuration: fixedConfiguration,
                allowsPaging: allowsPaging, keyboard: keyboard)
        } else {
            GeometryReader { geometry in
                // The body owns month scrolling. This outer view only moves when the header and one
                // readable row cannot fit; otherwise its content fits exactly and it stays still.
                // The axis stays `.vertical` even then: switching it to [] in a tall host leaves
                // UIKit's nested scroll offset out of sync with the rendered day positions on iOS.
                ScrollView(.vertical, showsIndicators: CalendarScrollChrome.showsIndicators) {
                    VStack(spacing: metrics.rowSpacing) {
                        CalendarPinnedHeader(
                            viewModel: viewModel, configuration: configuration,
                            allowsPaging: allowsPaging
                        ) { headerHeight = $0 }

                        CalendarBodyVerticalContainer(keyboard: keyboard)
                            .frame(
                                height: max(
                                    metrics.minRowHeight + metrics.weekdayHeaderMinHeight,
                                    geometry.size.height - headerHeight - metrics.rowSpacing))
                    }
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var fixedConfiguration: CalendarConfiguration {
        var fixed = configuration
        if hasCompanionMonth && fixed.scrollMode == .vertical { fixed.scrollMode = .none }
        return fixed
    }
}

/// A single vertical owner for fixed/paged months: headers and every week remain reachable.
///
/// The Today control sits at the top of this same scroller, so in a short host a late-month day can
/// sit below the fold after navigation. Today and keyboard requests therefore reveal their day here,
/// but only once the month containing it is the one on screen: a fixed month fades between grids,
/// and scrolling before the swap would find no cell, or the old grid's overflow cell for that date.
private struct CalendarFixedSurface: View {
    let viewModel: CalendarViewModel
    let configuration: CalendarConfiguration
    let allowsPaging: Bool
    let keyboard: CalendarKeyboardCursor
    @Environment(\.calendarMetrics) private var metrics
    @Environment(\.calendarContentWidth) private var contentWidth
    @State private var reveal = CalendarDayRevealQueue()
    private let logger = Logger.swiftUICalendar(for: Self.self)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: CalendarScrollChrome.showsIndicators) {
                VStack(spacing: metrics.rowSpacing) {
                    CalendarPinnedHeader(
                        viewModel: viewModel, configuration: configuration,
                        allowsPaging: allowsPaging)

                    if configuration.scrollMode == .none {
                        CalendarFixedMonthView(
                            viewModel: viewModel, layoutWidth: contentWidth, keyboard: keyboard
                        ) { month in
                            reveal.displayedMonth = month
                            flushReveal(displayedMonth: month, proxy: proxy)
                        }
                    } else {
                        CalendarBodyHorizontalView(
                            viewModel: viewModel, allowsPaging: allowsPaging, keyboard: keyboard)
                    }
                }
                .frame(maxWidth: .infinity)
                // A fixed month in a fold has no other touch way to change month; the pager owns
                // its own swipe.
                .modifier(
                    FoldedMonthSwipe(
                        viewModel: viewModel,
                        isEnabled: allowsPaging && configuration.scrollMode == .none))
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: keyboard.scrollRequest) { _, request in
                guard keyboard.isActive, let request else { return }
                requestReveal(of: request.dayStart, proxy: proxy)
            }
            .onChange(of: viewModel.todayScrollRequest) { _, _ in
                // `todayReference`, not `currentDate`: an externally owned model only moves
                // `currentDate` once its owner applies the Today action.
                let today = viewModel.engine.calendar.startOfDay(for: viewModel.todayReference)
                requestReveal(of: today, proxy: proxy)
            }
            .onChange(of: viewModel.visibleMonth) { _, month in
                // The pager shows the model's month at once; the fixed month reports its own swap.
                guard configuration.scrollMode != .none else { return }
                flushReveal(displayedMonth: month, proxy: proxy)
            }
        }
    }

    /// The month whose grid is on screen now, which lags the model while a fixed month fades.
    private var displayedMonth: MonthIdentifier {
        configuration.scrollMode == .none
            ? reveal.displayedMonth ?? viewModel.visibleMonth : viewModel.visibleMonth
    }

    private func requestReveal(of dayStart: Date, proxy: ScrollViewProxy) {
        let month = viewModel.engine.month(containing: dayStart)
        // A folded layout's second month scrolls itself; see `CalendarCompanionMonthView`.
        guard month != keyboard.companionMonth || month == viewModel.visibleMonth else {
            reveal.clear()
            return
        }
        reveal.enqueue(dayStart, displayedMonth: displayedMonth)
        logger.debug("Queued day reveal in month \(month.month), year \(month.year)")
        flushReveal(displayedMonth: displayedMonth, proxy: proxy)
    }

    private func flushReveal(displayedMonth: MonthIdentifier, proxy: ScrollViewProxy) {
        guard let dayStart = reveal.pending else { return }
        let target = viewModel.engine.month(containing: dayStart)
        guard target == displayedMonth else {
            guard displayedMonth != reveal.queuedFrom else { return }
            // A different month settled first: the person navigated elsewhere, so drop the reveal
            // rather than jumping when its month comes back later.
            logger.debug(
                "Dropped day reveal; displayed month \(displayedMonth.month), year \(displayedMonth.year)"
            )
            reveal.clear()
            return
        }
        reveal.clear()
        proxy.scrollTo(MonthSnapshot.Day.identity(for: dayStart))
        logger.debug("Revealed day in month \(target.month), year \(target.year)")
    }
}

/// Bookkeeping for ``CalendarFixedSurface``'s pending reveal.
///
/// A reference type rather than `@State` values so recording a request or a month swap does not
/// invalidate the surface's body.
@MainActor
private final class CalendarDayRevealQueue {
    /// Start of the day awaiting reveal, normalized like every scroll identity in the grid.
    private(set) var pending: Date?
    /// The month on screen when the reveal was queued; still showing it is not a reason to drop it.
    private(set) var queuedFrom: MonthIdentifier?
    /// The fixed month's grid as last reported, `nil` until it first reports.
    var displayedMonth: MonthIdentifier?

    func enqueue(_ dayStart: Date, displayedMonth: MonthIdentifier) {
        pending = dayStart
        queuedFrom = displayedMonth
    }

    func clear() {
        pending = nil
        queuedFrom = nil
    }
}

/// The Today control and navigation header, held at the viewport's leading edge while the grid
/// beneath scrolls horizontally.
private struct CalendarPinnedHeader: View {
    let viewModel: CalendarViewModel
    let configuration: CalendarConfiguration
    let allowsPaging: Bool
    /// Reports the header's height, for a host that sizes the body beneath it.
    var onHeightChange: ((CGFloat) -> Void)? = nil
    @Environment(\.calendarMetrics) private var metrics
    @Environment(\.calendarViewportWidth) private var viewportWidth
    @Environment(\.calendarPanelHeaders) private var panelHeaders

    var body: some View {
        VStack(spacing: metrics.rowSpacing) {
            #if os(iOS)
            CalendarTodayControl(viewModel: viewModel)
            #endif
            if configuration.showsHeader { CalendarHeaderControl() }
        }
        .frame(width: viewportWidth)
        .fixedSize(horizontal: false, vertical: true)
        .visualEffect { content, geometry in
            content.offset(
                x: !allowsPaging && configuration.layout.overflow == .automatic
                    ? -geometry.frame(in: .scrollView(axis: .horizontal)).minX : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            panelHeaders?.primaryHeight = $0
            onHeightChange?($0)
        }
    }
}

private struct CalendarHeaderControl: View {
    @Environment(\.calendarConfiguration) private var configuration
    @Environment(\.calendarMetrics) private var metrics
    @Environment(\.calendarViewportWidth) private var viewportWidth

    var body: some View {
        CalendarHeaderView()
            .frame(width: viewportWidth)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: metrics.headerRowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(iOS)
private struct CalendarTodayControl: View {
    @Environment(\.calendarConfiguration) private var configuration
    @Environment(\.calendarMetrics) private var metrics
    let viewModel: CalendarViewModel
    @Environment(\.calendarViewportWidth) private var viewportWidth

    /// The width of the month grid beneath, resolved the way each body resolves its own.
    ///
    /// Once a day cell saturates `maxCellSize` the grid stops filling the viewport and sits centered
    /// in it, as on an iPad. Today follows the grid's trailing edge rather than the viewport's, so it
    /// stays over the calendar it controls.
    private var gridWidth: CGFloat? {
        guard let viewportWidth else { return nil }
        let containerWidth =
            switch configuration.scrollMode {
            case .vertical:
                viewportWidth - 2 * metrics.monthInset
            case .horizontal:
                metrics.pageWidth(containerWidth: viewportWidth)
            case .none:
                viewportWidth
            }
        let grid = CalendarGridLayout(
            containerWidth: containerWidth, metrics: metrics, sizing: configuration.gridSizing)
        return min(viewportWidth, grid.gridWidth)
    }

    var body: some View {
        HStack {
            Spacer()
            Button {
                viewModel.goToToday()
            } label: {
                Text("Calendar.Today".localized(locale: viewModel.locale))
                    .frame(minWidth: metrics.minimumHitTarget, minHeight: metrics.minimumHitTarget)
                    .contentShape(Rectangle())
            }
            // Today can fall outside `dateRange` (for example, a past-only calendar).
            .disabled(!viewModel.canGoToToday)
            .accessibilityIdentifier(CalendarAccessibilityID.todayButton)
        }
        .padding(.trailing, metrics.todayTrailingPadding)
        .frame(width: gridWidth, alignment: .trailing)
        .frame(width: viewportWidth)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif

#Preview("Calendar") {
    CalendarView(model: .test(identifier: .persian))
        .frame(height: 520)
}

private struct CalendarBodyVerticalContainer: View {
    let keyboard: CalendarKeyboardCursor

    var body: some View {
        CalendarBodyVerticalView(keyboard: keyboard)
    }
}
