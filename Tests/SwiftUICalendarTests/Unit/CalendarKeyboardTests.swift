import SwiftUI
import Testing

@testable import SwiftUICalendar

@MainActor
@Suite("Calendar keyboard navigation")
struct CalendarKeyboardTests {
    @Test("Arrows follow layout direction")
    func direction() {
        #expect(CalendarKeyboardCursor.dayOffset(for: .leftArrow, direction: .leftToRight) == -1)
        #expect(CalendarKeyboardCursor.dayOffset(for: .leftArrow, direction: .rightToLeft) == 1)
        #expect(CalendarKeyboardCursor.dayOffset(for: .rightArrow, direction: .rightToLeft) == -1)
        #expect(CalendarKeyboardCursor.dayOffset(for: .rightArrow, direction: .leftToRight) == 1)
        #expect(CalendarKeyboardCursor.dayOffset(for: .upArrow, direction: .rightToLeft) == -7)
        #expect(CalendarKeyboardCursor.dayOffset(for: .downArrow, direction: .leftToRight) == 7)
        #expect(CalendarKeyboardCursor.dayOffset(for: .space, direction: .leftToRight) == nil)
    }

    @Test(
        "Movement preserves selection until activation",
        arguments: [
            Calendar.Identifier.gregorian, .persian,
        ], [CalendarSelection.single(nil), .range(nil, nil), .multiple([])])
    func movement(identifier: Calendar.Identifier, selection: CalendarSelection) throws {
        let model = CalendarViewModel.test(identifier: identifier, selection: selection)
        let start = model.engine.calendar.startOfDay(for: model.currentDate)
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        #expect(try cursor.move(days: 7, model: model))
        let destination = try #require(cursor.date)
        #expect(model.engine.calendar.dateComponents([.day], from: start, to: destination).day == 7)
        #expect(model.selection == selection)
        #expect(cursor.isFocused(destination))
        cursor.select(model: model)
        #expect(model.isSelected(date: destination))
        cursor.isActive = false
        #expect(!cursor.isFocused(destination))
    }

    @Test(
        "Movement crosses month boundaries", arguments: [Calendar.Identifier.gregorian, .persian])
    func monthBoundary(identifier: Calendar.Identifier) throws {
        let model = CalendarViewModel.test(identifier: identifier)
        let interval = try #require(
            model.engine.calendar.dateInterval(of: .month, for: model.currentDate))
        let last = try #require(
            model.engine.calendar.date(byAdding: .day, value: -1, to: interval.end))
        try model.navigate(to: last)
        let original = model.visibleMonth
        let cursor = CalendarKeyboardCursor()
        #expect(try cursor.move(days: 1, model: model))
        #expect(model.visibleMonth != original)
        #expect(model.engine.calendar.component(.day, from: try #require(cursor.date)) == 1)
    }

    @Test(
        "Arrow movement within a folded spread keeps its months in place",
        arguments: [Calendar.Identifier.gregorian, .persian])
    func foldedSpreadMovement(identifier: Calendar.Identifier) throws {
        let model = CalendarViewModel.test(identifier: identifier)
        let current = model.currentDate
        let next = try #require(model.monthIdentifier(offset: 1))
        let cursor = CalendarKeyboardCursor()
        cursor.companionMonth = next
        cursor.date = try #require(model.engine.navigationDate(in: next, preferredDay: 15))
        #expect(try cursor.move(days: 1, model: model))
        #expect(model.currentDate == current)
        let advanced = try #require(cursor.date)
        #expect(model.engine.calendar.component(.day, from: advanced) == 16)
        let interval = try #require(model.engine.calendar.dateInterval(of: .month, for: advanced))
        cursor.date = try #require(
            model.engine.calendar.date(byAdding: .day, value: -1, to: interval.end))
        #expect(try cursor.move(days: 1, model: model))
        let outside = try #require(cursor.date)
        #expect(model.engine.month(containing: outside) == model.visibleMonth)
        #expect(model.currentDate != current)
    }

    @Test(
        "Folded month shortcuts advance from the focused companion date",
        arguments: [Calendar.Identifier.gregorian, .persian])
    func foldedMonthShortcut(identifier: Calendar.Identifier) throws {
        let model = CalendarViewModel.test(identifier: identifier)
        let original = model.visibleMonth
        let next = try #require(model.monthIdentifier(offset: 1))
        let following = try #require(model.monthIdentifier(offset: 2))
        let cursor = CalendarKeyboardCursor()
        cursor.companionMonth = next
        cursor.date = try #require(model.engine.navigationDate(in: next, preferredDay: 15))
        #expect(try cursor.moveMonths(-1, model: model))
        #expect(model.visibleMonth == original)
        let previous = try #require(cursor.date)
        #expect(model.engine.calendar.component(.day, from: previous) == 15)
        #expect(try cursor.moveMonths(1, model: model))
        #expect(model.visibleMonth == original)
        #expect(try cursor.moveMonths(1, model: model))
        #expect(model.visibleMonth == following)
        let advanced = try #require(cursor.date)
        #expect(model.engine.calendar.component(.day, from: advanced) == 15)
    }

    @Test("Folded keyboard movement respects bounds and external state ownership")
    func foldedControlledMovement() throws {
        let seed = CalendarViewModel.test()
        let next = try #require(seed.monthIdentifier(offset: 1))
        let nextDate = try #require(seed.engine.navigationDate(in: next, preferredDay: 15))
        var state = seed.state
        try state.setDateRange(.onOrBefore(nextDate))
        var actions: [CalendarAction] = []
        let model = CalendarViewModel(state: state) { actions.append($0) }
        let cursor = CalendarKeyboardCursor()
        cursor.companionMonth = next
        cursor.date = try #require(
            model.engine.calendar.date(byAdding: .day, value: -1, to: nextDate))
        #expect(try cursor.move(days: 1, model: model))
        let focused = cursor.date
        #expect(actions.isEmpty)
        #expect(try !cursor.move(days: 1, model: model))
        #expect(try !cursor.moveMonths(1, model: model))
        #expect(cursor.date == focused)
        #expect(cursor.select(model: model))
        let selected = try #require(cursor.date)
        #expect(actions == [.select(selected, navigating: false)])
        #expect(model.state == state)
    }

    @Test("A hidden companion returns a cursor in it to the visible month")
    func hiddenCompanionReturnsCursor() throws {
        let model = CalendarViewModel.test(identifier: .gregorian)
        let next = try #require(model.monthIdentifier(offset: 1))
        let cursor = CalendarKeyboardCursor()
        cursor.updateCompanionMonth(next, model: model)
        let companionDate = try #require(model.engine.navigationDate(in: next, preferredDay: 15))
        cursor.date = companionDate
        cursor.updateCompanionMonth(next, model: model)
        #expect(cursor.date == companionDate)
        let visible = model.visibleMonth
        cursor.updateCompanionMonth(nil, model: model)
        #expect(cursor.companionMonth == nil)
        #expect(model.visibleMonth == visible)
        let followed = try #require(cursor.date)
        #expect(model.engine.month(containing: followed) == visible)
        cursor.updateCompanionMonth(nil, model: model)
        #expect(cursor.date == followed)
    }

    @Test("Range limits stop movement without changing focus")
    func rangeBoundary() throws {
        let model = CalendarViewModel.test()
        let cursor = CalendarKeyboardCursor()
        try model.navigate(to: model.dateRange.lowerBound)
        cursor.date = model.currentDate
        #expect(try !cursor.move(days: -1, model: model))
        #expect(cursor.date == model.dateRange.lowerBound)
        try model.navigate(to: model.dateRange.upperBound)
        cursor.date = model.currentDate
        #expect(try !cursor.move(days: 1, model: model))
        #expect(cursor.date == model.dateRange.upperBound)
    }

    @Test("External state receives navigation and selection actions")
    func externalState() throws {
        let seed = CalendarViewModel.test()
        var actions: [CalendarAction] = []
        let model = CalendarViewModel(state: seed.state) { actions.append($0) }
        let cursor = CalendarKeyboardCursor()
        try cursor.move(days: 1, model: model)
        let date = try #require(cursor.date)
        cursor.select(model: model)
        #expect(actions.count == 2)
        guard case .navigate(let destination) = actions.first else {
            Issue.record("Expected a navigation action")
            return
        }
        #expect(model.engine.calendar.isDate(destination, inSameDayAs: date))
        #expect(actions.last == .select(date, navigating: false))
        #expect(model.state == seed.state)
    }

    @Test("An absent or invalid cursor cannot select a day")
    func invalidSelection() {
        let model = CalendarViewModel.test()
        let cursor = CalendarKeyboardCursor()
        cursor.select(model: model)
        #expect(model.selection == .single(nil))
        cursor.date = .distantPast
        cursor.select(model: model)
        #expect(model.selection == .single(nil))
    }

    // MARK: - Scroll requests

    /// The vertically scrolling body navigates the model when a scroll settles, and the cursor
    /// follows that navigation. If following also asked the scroll containers to move, the list would
    /// scroll itself in response to the user's own fling.
    @Test("Following a navigation moves the cursor without requesting a scroll")
    func followDoesNotRequestScroll() throws {
        let model = CalendarViewModel.test()
        let calendar = model.engine.calendar
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        #expect(try cursor.move(days: 1, model: model))
        let keyboardRequest = try #require(cursor.scrollRequest)

        // Exactly what a settled scroll does: navigate, then let the cursor catch up.
        let elsewhere = try #require(
            calendar.date(byAdding: .day, value: 9, to: model.currentDate))
        try model.navigate(to: elsewhere)
        cursor.follow(model.currentDate, calendar: calendar)

        #expect(cursor.date == calendar.startOfDay(for: model.currentDate))
        #expect(
            cursor.scrollRequest == keyboardRequest,
            "following a navigation must not ask the scroll containers to move")
    }

    @Test("Keyboard movement always produces a distinct scroll request")
    func scrollRequestsAreDistinct() throws {
        let model = CalendarViewModel.test()
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        #expect(try cursor.move(days: 1, model: model))
        let first = try #require(cursor.scrollRequest)
        #expect(first.identity == MonthSnapshot.Day.identity(for: first.dayStart))
        #expect(try cursor.move(days: -1, model: model))
        #expect(try cursor.move(days: 1, model: model))
        let third = try #require(cursor.scrollRequest)
        // Same destination as `first`, so only the generation distinguishes them - without it
        // `onChange` would not fire and the cell would never scroll back into view.
        #expect(third.dayStart == first.dayStart)
        #expect(third != first)
    }

    /// `ScrollViewProxy.scrollTo(_:)` only reaches a cell through the exact id the grid tagged it
    /// with, so a cursor holding a start-of-day date has to resolve that same id.
    @Test(
        "A day cell's scroll identity matches its normalized date",
        arguments: [Calendar.Identifier.gregorian, .persian])
    func scrollIdentityMatchesCell(identifier: Calendar.Identifier) throws {
        let model = CalendarViewModel.test(identifier: identifier)
        let month = try #require(model.monthIdentifier())
        let snapshot = try #require(model.monthSnapshot(for: month))
        let days = snapshot.days.filter(\.isInDisplayedMonth)
        #expect(!days.isEmpty)
        for day in days {
            let dayStart = try #require(day.dayStart)
            #expect(MonthSnapshot.Day.identity(for: dayStart) == day.id)
        }
    }

    @Test("Refused month and today shortcuts leave the cursor unchanged")
    func refusedMonthAndToday() throws {
        let calendar = Calendar(identifier: .gregorian)
        let current = try #require(
            calendar.date(from: DateComponents(year: 2025, month: 6, day: 1)))
        let rangeEnd = try #require(
            calendar.date(from: DateComponents(year: 2025, month: 6, day: 30)))
        let state = try CalendarState(
            currentDate: current,
            dateRange: current...rangeEnd)
        let model = CalendarViewModel(state: state)
        let cursor = CalendarKeyboardCursor()
        cursor.follow(current, calendar: calendar)

        #expect(try !cursor.moveMonths(1, model: model))
        #expect(!cursor.goToToday(model: model))
        #expect(cursor.date == calendar.startOfDay(for: current))
        #expect(cursor.scrollRequest == nil)
    }

    // MARK: - Focus matching

    /// The grid compares the cursor against each day's `dayStart`. Comparing against `date` - which
    /// keeps whatever time-of-day the month arithmetic produced - can silently never match.
    @Test(
        "The focus ring matches the grid's normalized day",
        arguments: [Calendar.Identifier.gregorian, .persian])
    func focusMatchesSnapshotDay(identifier: Calendar.Identifier) throws {
        let model = CalendarViewModel.test(identifier: identifier)
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        #expect(try cursor.move(days: 1, model: model))
        let focused = try #require(cursor.date)

        let month = try #require(model.monthIdentifier())
        let snapshot = try #require(model.monthSnapshot(for: month))
        let matches = snapshot.days.filter { day in
            guard let dayStart = day.dayStart else { return false }
            return cursor.isFocused(dayStart)
        }
        #expect(matches.count == 1, "exactly one cell should carry the focus ring")
        #expect(try #require(matches.first?.dayStart) == focused)
    }

    // MARK: - Refused shortcuts

    /// A refused shortcut has to report failure so the view can return `.ignored` and let the host
    /// app see a key the calendar did nothing with.
    @Test("Movement past the date range reports failure")
    func refusedMovementReportsFailure() throws {
        let model = CalendarViewModel.test()
        let cursor = CalendarKeyboardCursor()
        try model.navigate(to: model.dateRange.upperBound)
        cursor.follow(model.currentDate, calendar: model.engine.calendar)
        #expect(try !cursor.move(days: 1, model: model))
        #expect(cursor.scrollRequest == nil, "a refused move must not request a scroll")
    }

    @Test("Selecting without a cursor reports failure")
    func refusedSelectionReportsFailure() {
        let model = CalendarViewModel.test()
        let cursor = CalendarKeyboardCursor()
        #expect(!cursor.select(model: model))
        cursor.date = .distantPast
        #expect(!cursor.select(model: model))
        #expect(model.selection == .single(nil))
    }

    @Test("Month movement and Today report success inside the range")
    func monthAndTodaySucceed() throws {
        let model = CalendarViewModel.test()
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        #expect(try cursor.moveMonths(1, model: model))
        #expect(cursor.scrollRequest != nil)
        #expect(cursor.goToToday(model: model))
        #expect(
            cursor.date == model.engine.calendar.startOfDay(for: model.currentDate))
    }

    @Test("Command arrows follow layout direction by month")
    func monthOffsetDirection() {
        #expect(CalendarKeyboardCursor.monthOffset(for: .leftArrow, direction: .leftToRight) == -1)
        #expect(CalendarKeyboardCursor.monthOffset(for: .rightArrow, direction: .leftToRight) == 1)
        // In a right-to-left calendar the next month lies to the left.
        #expect(CalendarKeyboardCursor.monthOffset(for: .leftArrow, direction: .rightToLeft) == 1)
        #expect(CalendarKeyboardCursor.monthOffset(for: .rightArrow, direction: .rightToLeft) == -1)
        #expect(CalendarKeyboardCursor.monthOffset(for: .upArrow, direction: .leftToRight) == nil)
        #expect(CalendarKeyboardCursor.monthOffset(for: .space, direction: .leftToRight) == nil)
    }

    // MARK: - Modifier filtering

    /// Caps Lock, and the numeric-pad and function flags AppKit attaches to arrow keys, must not
    /// turn a plain arrow or a ⌘-shortcut into an unrecognized chord.
    @Test("Only meaningful modifiers are compared")
    func meaningfulModifiers() {
        #expect(CalendarKeyboardCursor.meaningfulModifiers(.capsLock).isEmpty)
        #expect(CalendarKeyboardCursor.meaningfulModifiers(.numericPad).isEmpty)
        #expect(CalendarKeyboardCursor.meaningfulModifiers([.command, .capsLock]) == .command)
        #expect(CalendarKeyboardCursor.meaningfulModifiers([.command, .numericPad]) == .command)
        #expect(CalendarKeyboardCursor.meaningfulModifiers(.shift) == .shift)
        #expect(
            CalendarKeyboardCursor.meaningfulModifiers([.command, .option]) == [.command, .option])
    }

    // MARK: - Store-owned state

    /// When a store owns the state, navigation only sends an action and `currentDate` lags until the
    /// store renders back in. The cursor must still land on the month it moved to.
    @Test("Month movement lands on the new month when a store owns the state")
    func externalMonthMovement() throws {
        let seed = CalendarViewModel.test()
        var actions: [CalendarAction] = []
        let model = CalendarViewModel(state: seed.state) { actions.append($0) }
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        let month = try #require(model.monthIdentifier(offset: 1))

        #expect(try cursor.moveMonths(1, model: model))

        var expected = seed.state
        try expected.apply(.navigateMonth(month))
        let calendar = model.engine.calendar
        #expect(model.state == seed.state, "the store owns state; the model must not mutate it")
        #expect(cursor.date == calendar.startOfDay(for: expected.currentDate))
        #expect(cursor.scrollRequest?.dayStart == calendar.startOfDay(for: expected.currentDate))
        #expect(
            engineMonth(of: try #require(cursor.date), in: model) != model.visibleMonth,
            "the cursor stayed on the month being left")
        #expect(actions == [.navigateMonth(month)])
    }

    @Test("Today lands on today when a store owns the state")
    func externalToday() throws {
        var away = CalendarViewModel.test().state
        try away.apply(.offsetMonths(3))
        var actions: [CalendarAction] = []
        let model = CalendarViewModel(state: away) { actions.append($0) }
        let cursor = CalendarKeyboardCursor()
        cursor.isActive = true
        cursor.hasSeenKeyInput = true

        #expect(cursor.goToToday(model: model))

        let calendar = model.engine.calendar
        #expect(cursor.date == calendar.startOfDay(for: Date()))
        #expect(model.state == away)
        #expect(actions == [.today])
    }

    /// A tap takes focus at the tapped day, but the ring waits for a key: a touch-only user who
    /// taps days must never see it.
    @Test("A tapped day takes focus silently until a key arrives")
    func tapFocusIsSilentUntilKeyInput() throws {
        let cursor = CalendarKeyboardCursor()
        let day = Calendar(identifier: .gregorian).startOfDay(for: Date())
        let before = cursor.focusRequest

        cursor.requestFocus(at: day)
        #expect(cursor.focusRequest == before + 1)
        #expect(cursor.takePendingFocusDate() == day)
        #expect(cursor.takePendingFocusDate() == nil, "the pending day is consumed once")

        cursor.date = day
        cursor.isActive = true
        #expect(!cursor.isFocused(day), "no ring before any key press")
        cursor.hasSeenKeyInput = true
        #expect(cursor.isFocused(day))
    }

    private func engineMonth(of date: Date, in model: CalendarViewModel) -> MonthIdentifier? {
        model.engine.month(containing: date)
    }
}

#if os(macOS)
@MainActor
@Suite("Day activation keyboard wiring", .serialized)
struct CalendarDayActivationTests {
    @Test(
        "Rendered day activation requests focus",
        arguments: [
            CalendarConfiguration.ScrollMode.none, .vertical, .horizontal,
        ], [Calendar.Identifier.gregorian, .persian])
    func activation(mode: CalendarConfiguration.ScrollMode, identifier: Calendar.Identifier)
        throws
    {
        let model = CalendarViewModel.snapshot(identifier: identifier)
        let cursor = CalendarKeyboardCursor()
        let actions = DayActions()
        let theme = Theme()
        theme.day.setDayContent { context in
            ActivationDay(context: context, actions: actions)
        }
        let hosted = hostView(
            Body(mode: mode, model: model, cursor: cursor)
                .environment(model)
                .environment(theme)
                .environment(Typography.default)
                .environment(\.calendarConfiguration, .init(scrollMode: mode)),
            size: CGSize(width: 600, height: 800))
        defer { hosted.window.contentView = nil }
        #expect(waitForStableRender(hosted.hosting))
        let select = try #require(actions.select)
        let date = try #require(actions.date)
        let dayStart = model.engine.calendar.startOfDay(for: date)

        select()
        #expect(cursor.focusRequest == 1)
        #expect(
            !cursor.isFocused(dayStart),
            "a tap alone must not draw the focus ring for a touch-only user")
        #expect(model.isSelected(date: date))
        #expect(cursor.scrollRequest == nil, "selection never asks a container to scroll")

        // What `CalendarView` does once focus lands, and what a key press then adds.
        let pendingDate = try #require(cursor.takePendingFocusDate())
        cursor.date = pendingDate
        #expect(cursor.date == dayStart, "focus lands on the tapped day")
        cursor.isActive = true
        cursor.hasSeenKeyInput = true
        #expect(cursor.isFocused(dayStart))
        #expect(try cursor.move(days: 1, model: model))
        #expect(
            model.engine.calendar.dateComponents(
                [.day], from: dayStart, to: try #require(cursor.date)
            )
            .day == 1)
    }

    private struct Body: View {
        let mode: CalendarConfiguration.ScrollMode
        let model: CalendarViewModel
        let cursor: CalendarKeyboardCursor

        var body: some View {
            switch mode {
            case .none: CalendarBodyView(keyboard: cursor)
            case .vertical: CalendarBodyVerticalView(keyboard: cursor)
            case .horizontal: CalendarBodyHorizontalView(viewModel: model, keyboard: cursor)
            }
        }
    }

    private struct ActivationDay: CalendarDayView {
        let context: CalendarDayContext
        var actions: DayActions?

        init(context: CalendarDayContext) { self.context = context }

        init(context: CalendarDayContext, actions: DayActions) {
            self.context = context
            self.actions = actions
        }

        var body: some View {
            Text(context.dayLabel).onAppear {
                if context.isInCurrentMonth && context.isEnabled {
                    actions?.select = { context.onSelect(context.date) }
                    actions?.date = context.date
                }
            }
        }
    }

    private final class DayActions {
        var select: (() -> Void)?
        var date: Date?
    }
}
#endif
