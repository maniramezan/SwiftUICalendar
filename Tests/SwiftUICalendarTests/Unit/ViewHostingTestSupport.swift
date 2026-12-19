#if os(macOS)

import AppKit
import SwiftUI
import Testing
import TestCommonsUI

@testable import SwiftUICalendar

@MainActor
func hostView<V: View>(
    _ view: V,
    size: CGSize = CGSize(width: 390, height: 420)
) -> (window: NSWindow, hosting: NSHostingView<V>) {
    let hosted = HostedView(view, size: size, visible: false)
    _ = hosted.renderPNG()
    return (window: hosted.window, hosting: hosted.hosting)
}

/// Forces a full layout pass and renders the view to PNG data. Used to compare actual
/// rendered pixel content between two hosting scenarios (e.g. a fresh render at some size vs.
/// an existing view resized to that size, as happens during a live device rotation).
@MainActor
func renderPNGData(_ view: NSView) -> Data? {
    ViewRendering.pngData(of: view)
}

/// Pumps the main run loop until `view` renders `requiredStableFrames` consecutive identical
/// frames, or `timeout` elapses.
///
/// A fixed `Task.sleep` is not a render-complete signal for a SwiftUI `NSHostingView`: after a
/// live model mutation the tree settles asynchronously over several run-loop turns (observation
/// delivery, `onChange`, `LazyVStack` scroll re-anchoring, implicit animations). Waiting for the
/// rendered pixels to stop changing makes that settle deterministic regardless of wall-clock
/// timing or how busy the shared run loop is under parallel test execution.
///
/// Note that pumping the run loop does let other main-queue work run, so a concurrently
/// executing `@MainActor` test can interleave here. Suites that host a live view and then assert
/// on the settled tree should be `.serialized` for that reason.
///
/// A view that renders *nothing* also produces identical consecutive frames, so a `true` return
/// means "the pixels stopped changing", not "the content arrived". Pair this with
/// ``expectNonBlankRender(_:size:_:sourceLocation:)`` whenever an empty render would otherwise
/// surface as a confusing downstream assertion on empty model state.
///
/// Returns `true` if the render stabilized, `false` if it timed out (the caller may still
/// snapshot the last frame; a genuinely wrong render is then caught by the assertion).
@discardableResult
@MainActor
func waitForStableRender(
    _ view: NSView,
    timeout: Duration = .seconds(5),
    minimumFrames: Int = 8,
    requiredStableFrames: Int = 4,
    pollInterval: Duration = .seconds(1.0 / 60)
) -> Bool {
    ViewRendering.waitForStableRender(
        view, timeout: timeout, minimumFrames: minimumFrames,
        requiredStableFrames: requiredStableFrames, pollInterval: pollInterval)
}

/// Re-runs ``waitForStableRender(_:timeout:minimumFrames:requiredStableFrames:pollInterval:)``
/// until `condition` holds or `attempts` settles have passed.
///
/// Animation-driven transitions (the fixed surface's month fade) finish on animation completions
/// that can lag well behind a stable frame on a loaded runner, so one settle is not always enough.
/// Returns whether `condition` held at the end.
@discardableResult
@MainActor
func waitForStableRender(
    _ view: NSView, attempts: Int = 8, until condition: () -> Bool
) -> Bool {
    for _ in 0..<attempts {
        waitForStableRender(view)
        if condition() { return true }
    }
    return condition()
}

// MARK: - Blank-render Detection

/// Renders an empty view at `size`, to compare a hosted view's pixels against.
///
/// ``waitForStableRender(_:timeout:minimumFrames:requiredStableFrames:pollInterval:)`` reports
/// success as soon as consecutive frames stop changing, and a view that renders nothing
/// stabilizes immediately. Comparing against this reference turns a silently blank render into
/// an explicit failure instead of a puzzling assertion on empty collected state further down.
@MainActor
func blankFrameData(size: CGSize) -> Data? {
    let blank = hostView(
        Color.clear.frame(width: size.width, height: size.height), size: size)
    defer { blank.window.contentView = nil }
    return renderPNGData(blank.hosting)
}

/// Fails when `view` rendered nothing at `size`, and returns its rendered frame.
@discardableResult
@MainActor
func expectNonBlankRender(
    _ view: NSView,
    size: CGSize,
    _ context: @autoclosure () -> String,
    sourceLocation: SourceLocation = #_sourceLocation
) -> Data? {
    let frame = renderPNGData(view)
    #expect(
        frame != nil, "render produced no frame (\(context()))", sourceLocation: sourceLocation)
    #expect(
        frame != blankFrameData(size: size),
        "view rendered blank (\(context()))", sourceLocation: sourceLocation)
    return frame
}

#endif
