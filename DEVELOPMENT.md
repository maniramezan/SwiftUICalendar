# Planning & Testing Playbook

## Change Checklist
- Run the builds and tests that **Required Test Runs** lists for every area the change touches (package sources/tests, sample app, tooling).
- Call out missing tests or assumptions in the final response.

## Build, Test, and Development Commands
- Run `swift package resolve` after changing package dependency requirements. Dependencies resolve from versioned remote releases; sibling repositories are not required.
- Use `swift build -c debug` for quick package builds.
- Use `swift test` for all package-level test targets.
- Use the Xcode sample project for interactive previews; the package exposes a library, not an executable.
- The sample project references the package by a path that ends in the checkout's own directory name (`../../../SwiftUICalendar`), because Xcode derives a local package's identity from the last path component. A git worktree builds the sample only when its directory is named `SwiftUICalendar`: `git worktree add ../worktrees/<branch>/SwiftUICalendar -b <branch>`. Any other name fails with "The package name “SwiftUICalendar” does not uniquely refer to a package".

## Testing Guidelines

### Framework
- Use Swift Testing (`import Testing`, `@Test`, `@Suite`) for all new tests.
- All test suites must be decorated `@MainActor` (models are `@Observable`).
- Use `CalendarViewModel.test(identifier:selection:)` for unit tests.
- Use `CalendarViewModel.snapshot(identifier:selection:)` (pins to June 1 2025) for snapshot tests.

### Mandatory Coverage Policy
Every PR that touches `Sources/` MUST include corresponding tests:
- **Logic change** → at least one `@Test` in `Tests/SwiftUICalendarTests/Unit/`.
- **New/changed view** → at least one snapshot test updated or added in `Tests/SwiftUICalendarTests/Snapshot/`.
- **New public API method** → positive case + edge/nil case.

### Structural Snapshot Tests
- Text baselines (`.txt`) stored in `Tests/SwiftUICalendarTests/Snapshot/__Snapshots__/`. They
  serialize rendering-relevant state, not pixels, so they are machine- and OS-independent.
- To (re)record: `SNAPSHOT_RECORD_MODE=all swift test --filter Snapshot`, then run once
  more without the env var to verify. Commit the regenerated `.txt` files; review the diff.
- `assertCalendarStructure(...)` / `assertDayContextStructure(...)`; renderer in `CalendarStructureRenderer.swift`.

### Required Test Scenarios per PR
1. Cover the affected scroll mode (`.none` / `.vertical` / `.horizontal`)
2. Cover Gregorian + at least one non-Gregorian calendar if calendar logic is touched
3. Cover the affected selection mode (`single` / `range` / `multiple`)

### Commands
```bash
swift package resolve         # after Package.swift changes
swift build -c debug          # quick compile check
swift test                    # all tests
MINIMUM_COVERAGE=80 bash ./scripts/check-coverage.sh
swift test --filter CalendarViewModel  # model logic tests only
swift test --filter Snapshot  # snapshot tests only
bash ./scripts/build-docs.sh  # build static DocC output
bash ./scripts/check-examples.sh  # compile public API usage without @testable
```

## Profiling

The calendar emits OSLog messages and signpost intervals on the `SwiftUICalendar` subsystem
(categories `Scroll` and `Rendering`). Use them before changing rendering code for performance —
see the Logging and Rendering Performance sections in `AGENTS.md`.

```bash
# Watch the calendar's own log stream while driving the sample app
log stream --predicate 'subsystem == "SwiftUICalendar"' --level debug

# Record signpost intervals against the frame timeline
xcrun xctrace record --template 'os_signpost' --attach <pid>
```

Intervals worth watching on a vertical scroll: `verticalScroll` brackets the gesture,
`settleScrollPosition` the model update it triggers, and `resolveMonthGeometry` /
`resolveMonthTitle` / `resolveMonthOffset` the work that only runs on a `CalendarRenderCache` miss.
A `resolve*` interval firing on every frame means the cache is being defeated.

## Release Checklist
- Confirm `README.md` installation examples point at the current release tag.
- Run `bash ./scripts/lint.sh`, `swift build -c debug`, `swift test`, `MINIMUM_COVERAGE=80 bash ./scripts/check-coverage.sh`, and `bash ./scripts/build-docs.sh`.
- Create a GitHub release for the tag, for example `1.0.0`, and use GitHub Releases for release notes.

## Required Test Runs
- Package changes (`Sources/`, `Tests/`, `Package.swift`, or shared resources): run `swift test`.
- Sample app changes (`Examples/SwiftUICalendarSample`): run the sample tests via Xcode build tooling (prefer `xcodebuild test`; fall back to `xcodebuild build` if no test scheme exists).
- Cross-cutting changes: run both the package tests and the sample app build/tests.
- CI runs the package tests on an iPad simulator in addition to macOS, including the iOS-only growth, multitasking-width and safe-area suites.
- The sample Dynamic Type suite runs on iPhone SE (3rd generation), iPhone Pro Max and iPad, covering default and accessibility text sizes and rotation.
- The coverage gate includes `SwiftUICalendar`, `SwiftUICalendarTCA` and `SwiftUICalendarAccessibility`; dependency sources are excluded.

## Snapshot Toolchain

Structural snapshots are plain text derived from the model and the pure layout math, so they compare
identically on any machine — a green local `swift test` is authoritative and no CI re-recording step
is needed. `swift test` asserts them by default; `SNAPSHOT_ASSERTIONS=false swift test` skips the
snapshot suites for logic-only work.

Edit `Resources/Localizable.xcstrings` and run `python3 scripts/export-localizations.py` after changing translations. Generated `.strings` resources support SwiftPM builds, and lint checks that they match the catalog.

## TCA checks

Both integrations are tested by `swift test`, including exhaustive `TestStore` reducer
assertions and controlled-view structural snapshots. `SwiftUICalendarTCA` is an opt-in
product with unconditional target dependencies; no package trait is required.

Use Swift 6.4 or newer for all configurations. Run `swift package resolve` after manifest
changes and review any `Package.resolved` diff. CI selects an installed Swift 6.4+
toolchain and fails if none is available.
