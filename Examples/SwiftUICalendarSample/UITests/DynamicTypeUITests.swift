import SwiftUICalendarAccessibility
import UIKit
import XCTest

/// At a large text size the calendar must keep all seven columns reachable and keep its
/// header out of the day grid. Text only scales on iOS, so macOS-hosted tests cannot see this: it
/// once let the header's month and year controls grow inside a one-row frame and overlap the first
/// week.
final class DynamicTypeUITests: SampleUITestCase {
    private static let weekdayColumnCount = 7
    private static let dayCellTimeout: TimeInterval = 10
    private static let rotationTimeout: TimeInterval = 10
    private static let maximumHorizontalScrollAttempts = 8
    // Horizontal drags stay in the leading part of the window. A device can reserve a trailing
    // safe area (the iPhone Duo reserves 84pt), and a drag that starts there never reaches the
    // calendar's scroll view, so the window width is not the scrollable width.
    private static let horizontalDragNear: CGFloat = 0.1
    private static let horizontalDragFar: CGFloat = 0.7
    private static let revealDragStart: CGFloat = 0.9
    private static let revealDragEnd: CGFloat = 0.4
    private static let dragPressDuration: TimeInterval = 0.05
    private static let dragHoldDuration: TimeInterval = 0.2
    private static let dragEdgeClearance: CGFloat = 8
    private static let frameTolerance: CGFloat = 0.5
    private static let sizeFlag = "-UIPreferredContentSizeCategoryName"
    private static let hostInsetFlag = "-calendar-host-inset"
    private static let narrowHostWidth: CGFloat = 343

    override func setUpWithError() throws {
        try super.setUpWithError()
    }

    @MainActor
    func testNormalTextYearControlHasAccessibleHeight() {
        let app = launch(size: "UICTContentSizeCategoryL")
        let year = app.descendants(matching: .any)[CalendarAccessibilityID.yearButton].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: Self.dayCellTimeout))
        XCTAssertGreaterThanOrEqual(year.frame.height, 44)
        let month = app.descendants(matching: .any)[CalendarAccessibilityID.monthButton].firstMatch
        XCTAssertGreaterThanOrEqual(month.frame.width, 44)
        XCTAssertGreaterThanOrEqual(month.frame.height, 44)
        let settings = app.buttons[CalendarSampleAccessibilityID.settings]
        XCTAssertTrue(settings.exists)
        XCTAssertTrue(
            app.navigationBars["Calendar"].buttons[CalendarSampleAccessibilityID.settings].exists,
            "Settings must be in the calendar navigation bar")
        XCTAssertGreaterThanOrEqual(settings.frame.width, 44)
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44)
    }

    @MainActor
    func testSettingsRemainDismissibleAfterRotation() {
        let app = launch(size: "UICTContentSizeCategoryAccessibilityXXXL")
        app.openSettings()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIDevice.shared.orientation = .portrait
        let done = app.buttons[CalendarSampleAccessibilityID.done]
        XCTAssertTrue(done.waitForExistence(timeout: Self.dayCellTimeout))
        done.tap()
        let month = app.descendants(matching: .any)[CalendarAccessibilityID.monthButton].firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: Self.dayCellTimeout))
        XCTAssertTrue(month.isHittable)
        XCTAssertTrue(done.waitForNonExistence(timeout: Self.dayCellTimeout))
        XCTAssertTrue(app.navigationBars["Calendar"].exists)
    }

    @MainActor
    func testAccessibilityTextKeepsEdgeColumnsReachable() throws {
        try assertEdgeColumnsReachable(size: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    @MainActor
    func testLandscapeNormalTextKeepsEdgeColumnsReachable() throws {
        try assertEdgeColumnsReachable(
            size: "UICTContentSizeCategoryL", orientation: .landscapeLeft)
    }

    @MainActor
    func testLandscapeAccessibilityTextKeepsEdgeColumnsReachable() throws {
        try assertEdgeColumnsReachable(
            size: "UICTContentSizeCategoryAccessibilityXXXL", orientation: .landscapeLeft)
    }

    @MainActor
    func testNarrowHostKeepsNormalTextEdgeColumnsReachable() throws {
        try assertEdgeColumnsReachable(
            size: "UICTContentSizeCategoryL", hostWidth: Self.narrowHostWidth)
    }

    @MainActor
    func testNarrowHostKeepsAccessibilityTextEdgeColumnsReachable() throws {
        try assertEdgeColumnsReachable(
            size: "UICTContentSizeCategoryAccessibilityXXXL", hostWidth: Self.narrowHostWidth)
    }

    @MainActor
    func testAccessibilityTextKeepsTheHeaderAboveTheFirstWeek() throws {
        let app = launch(size: "UICTContentSizeCategoryAccessibilityXXXL")
        // The vertical calendar scrolls its months under the header, so only the modes that lay the
        // month out below it have a stable first row to compare against.
        for mode in [CalendarScrollMode.none, .horizontal] {
            app.chooseScrollMode(mode)
            let days = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", CalendarAccessibilityID.dayPrefix))
            XCTAssertTrue(days.firstMatch.waitForExistence(timeout: Self.dayCellTimeout))
            // One snapshot instead of a query per day and control. Every query is answered on the
            // app's main thread, and on a busy CI simulator each took 12 to 55 seconds, so the
            // three dozen this check used to make outlasted the test's time allowance.
            let elements = try app.snapshot().flattened
            let firstRowTop = try XCTUnwrap(
                elements
                    .filter {
                        $0.elementType == .button
                            && $0.identifier.hasPrefix(CalendarAccessibilityID.dayPrefix)
                            && $0.frame.width > 0
                    }
                    .map(\.frame.minY)
                    .min(),
                "\(mode): no day cell in the snapshot")
            for identifier in [
                CalendarAccessibilityID.monthButton, CalendarAccessibilityID.yearButton,
            ] {
                let control = try XCTUnwrap(
                    elements.first { $0.identifier == identifier }, "\(mode): no \(identifier)")
                XCTAssertLessThanOrEqual(
                    control.frame.maxY, firstRowTop + Self.frameTolerance,
                    "\(mode): \(identifier) ends at \(control.frame.maxY), below the first week at \(firstRowTop)"
                )
            }
        }
    }

    // MARK: - Helpers

    // The host width bounds the calendar, not the window, so reachability is judged inside it.
    @MainActor
    private func assertEdgeColumnsReachable(
        size: String, hostWidth: CGFloat? = nil, orientation: UIDeviceOrientation = .portrait
    ) throws {
        // CI run 38569309941 spent 80s and 45s relaunching between modes. Exercise the same
        // user session instead, restoring the leading column through real scrolling each time.
        let app = launch(size: size, hostWidth: hostWidth)
        XCUIDevice.shared.orientation = orientation
        if orientation.isLandscape {
            waitForWindow(in: app, matching: orientation)
        }
        let window = app.windows.firstMatch.frame
        if orientation.isLandscape {
            XCTAssertGreaterThan(window.width, window.height)
        }
        var bounds =
            hostWidth.map { width in
                window.insetBy(dx: max(0, (window.width - width) / 2), dy: 0)
            } ?? window
        if let hostWidth {
            // The fixture's padding sits inside any trailing safe area, so the hosted calendar can
            // be narrower than the host width. The calendar's own panel is the real viewport.
            let panel = app.descendants(matching: .any)[CalendarAccessibilityID.primaryPanel]
                .firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout: Self.dayCellTimeout))
            bounds = bounds.intersection(panel.frame)
            XCTAssertLessThanOrEqual(bounds.width, hostWidth + Self.frameTolerance)
        }
        for mode in CalendarScrollMode.allCases {
            try XCTContext.runActivity(named: "\(mode): both edge columns are reachable") { _ in
                returnToTop(in: app)
                app.chooseScrollMode(mode)
                let row = try visibleFullRow(in: app, bounds: bounds, mode: mode)
                let leading = try XCTUnwrap(row.first)
                let trailing = try XCTUnwrap(row.last)
                let rowY = dragY(forRowAt: leading.frame.midY, in: app)
                // Switching modes may retain a valid horizontal overflow offset. Bring the leading
                // date back into view without relaunching or changing the displayed month.
                for _ in 0..<Self.maximumHorizontalScrollAttempts
                where leading.frame.minX < bounds.minX - Self.frameTolerance {
                    dragHorizontally(
                        in: app, bounds: bounds, rowY: rowY,
                        from: Self.horizontalDragNear, to: Self.horizontalDragFar)
                }
                XCTAssertGreaterThanOrEqual(leading.frame.minX, bounds.minX - Self.frameTolerance)
                // Maximum text can require more than one viewport of horizontal travel. The drag
                // stays on the row's line even after the trailing date moves offscreen.
                for _ in 0..<Self.maximumHorizontalScrollAttempts
                where trailing.frame.maxX > bounds.maxX + Self.frameTolerance {
                    dragHorizontally(
                        in: app, bounds: bounds, rowY: rowY,
                        from: Self.horizontalDragFar, to: Self.horizontalDragNear)
                }
                XCTAssertLessThanOrEqual(
                    trailing.frame.maxX, bounds.maxX + Self.frameTolerance,
                    "\(mode): the trailing date must fit within the horizontal viewport")
            }
        }
    }

    @MainActor
    private func visibleFullRow(
        in app: XCUIApplication, bounds: CGRect, mode: CalendarScrollMode
    ) throws -> [XCUIElement] {
        let days = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", CalendarAccessibilityID.dayPrefix))
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: Self.dayCellTimeout))
        var lastRowsSummary = "no day buttons"
        for attempt in 0..<4 {
            // Find the row in one snapshot rather than querying every day cell's frame; only the
            // chosen row's cells are resolved as live elements.
            let snapshot = try app.snapshot()
            let populated = snapshot.flattened.filter {
                $0.elementType == .button
                    && $0.identifier.hasPrefix(CalendarAccessibilityID.dayPrefix)
                    && $0.frame.width > 0 && $0.frame.height > 0
            }
            let rows = Dictionary(grouping: populated) { Int($0.frame.minY.rounded()) }
            lastRowsSummary = rows.keys.sorted().map {
                "\($0):\(rows[$0, default: []].count)"
            }.joined(separator: ", ")
            for y in rows.keys.sorted() {
                let row = rows[y, default: []].sorted { $0.frame.minX < $1.frame.minX }
                guard row.count == Self.weekdayColumnCount,
                    let visible = row.first(where: { bounds.contains($0.frame) })
                else { continue }
                // At accessibility sizes a visible row can extend under the navigation bar.
                // Its frame still measures horizontal column reachability reliably.
                return row.map { app.buttons[$0.identifier] }
            }
            // Full Dynamic Type may put the first full week below the viewport. Reveal it;
            // never confuse an offscreen cached row with a clipped or unreachable date.
            if attempt < 3 { revealLowerRows(in: app) }
        }
        XCTFail(
            "\(mode.rawValue): no complete week could be revealed at maximum text size "
                + "(rows: \(lastRowsSummary))")
        return []
    }

    @MainActor
    private func waitForWindow(in app: XCUIApplication, matching orientation: UIDeviceOrientation) {
        let wantsLandscape = orientation.isLandscape
        let settled = NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return (frame.width > frame.height) == wantsLandscape
        }
        let expectation = XCTNSPredicateExpectation(predicate: settled, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation], timeout: Self.rotationTimeout), .completed,
            "the window never took the geometry of orientation \(orientation.rawValue)")
    }

    /// Scrolls the calendar up by about half a window. `swipeUp()` starts at the window's centre,
    /// which in landscape at large text is the month menu: the drag became a press-and-drag on the
    /// menu and nothing scrolled. Starting low in the window keeps the drag on the day grid, and
    /// the hold stops any fling from carrying the first full week past the top.
    @MainActor
    private func revealLowerRows(in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let start = window.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: Self.revealDragStart))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: Self.revealDragEnd))
        start.press(
            forDuration: Self.dragPressDuration, thenDragTo: end, withVelocity: .slow,
            thenHoldForDuration: Self.dragHoldDuration)
    }

    /// Scrolls the previous mode's reveal back, because the navigation bar's Settings button leaves
    /// the accessibility tree while the page is scrolled well under the bar. The next mode is
    /// chosen through that button.
    @MainActor
    private func returnToTop(in app: XCUIApplication) {
        let settings = app.buttons[CalendarSampleAccessibilityID.settings]
        let window = app.windows.firstMatch
        for _ in 0..<Self.maximumHorizontalScrollAttempts where !settings.exists {
            let start = window.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: Self.revealDragEnd))
            let end = window.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: Self.revealDragStart))
            start.press(
                forDuration: Self.dragPressDuration, thenDragTo: end, withVelocity: .slow,
                thenHoldForDuration: Self.dragHoldDuration)
        }
    }

    /// The row's own line, kept below the navigation bar and inside the window, so a horizontal
    /// drag moves the grid rather than pressing a header control or the bar.
    @MainActor
    private func dragY(forRowAt rowMidY: CGFloat, in app: XCUIApplication) -> CGFloat {
        let window = app.windows.firstMatch.frame
        let barBottom = app.navigationBars.firstMatch.frame.maxY
        return min(
            max(rowMidY, barBottom + Self.dragEdgeClearance),
            window.maxY - Self.dragEdgeClearance)
    }

    @MainActor
    private func dragHorizontally(
        in app: XCUIApplication, bounds: CGRect, rowY: CGFloat, from: CGFloat, to: CGFloat
    ) {
        let window = app.windows.firstMatch.frame
        let visibleY = rowY
        let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(
            CGVector(
                dx: bounds.minX - window.minX + bounds.width * from, dy: visibleY - window.minY))
        let end = origin.withOffset(
            CGVector(dx: bounds.minX - window.minX + bounds.width * to, dy: visibleY - window.minY))
        start.press(forDuration: Self.dragPressDuration, thenDragTo: end)
    }

    @MainActor
    private func launch(size: String, hostWidth: CGFloat? = nil) -> XCUIApplication {
        let app = sampleApplication()
        app.launchArguments += [Self.sizeFlag, size]
        if let hostWidth {
            // The fixture insets the host symmetrically, so the window width must be known first.
            app.launch()
            let inset = max(0, (app.windows.firstMatch.frame.width - hostWidth) / 2)
            app.terminate()
            app.launchArguments += [Self.hostInsetFlag, String(Double(inset))]
        }
        app.launch()
        return app
    }

    @MainActor
    private func columnPositionsInsideWindow(of app: XCUIApplication) -> Set<Int> {
        let days = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", CalendarAccessibilityID.dayPrefix))
        XCTAssertTrue(
            days.firstMatch.waitForExistence(timeout: Self.dayCellTimeout), "no day cell appeared")
        let bounds = app.windows.firstMatch.frame
        var positions = Set<Int>()
        for index in 0..<days.count {
            let frame = days.element(boundBy: index).frame
            guard frame.width > 0,
                frame.minX >= bounds.minX - Self.frameTolerance,
                frame.maxX <= bounds.maxX + Self.frameTolerance
            else { continue }
            positions.insert(Int(frame.minX.rounded()))
        }
        return positions
    }
}
