// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class TourTests: XCTestCase {
    private func course(_ fixture: WelcomeFixture) -> TourCourse {
        TourCourse(controller: fixture.controller, monitor: fixture.controller.monitorForInteraction())
    }

    private func tour(
        _ fixture: WelcomeFixture, isRequired: Bool = false,
        wait: @escaping @MainActor (Duration) async throws -> Void = { _ in },
        finish: @escaping @MainActor () -> Void = {}
    ) -> TourModel {
        TourModel(
            controller: fixture.controller, isRequired: isRequired,
            monitor: { fixture.controller.monitorForInteraction() }, wait: wait, finish: finish
        )
    }

    private func inEveryLayout(_ fixture: WelcomeFixture, _ check: (String) throws -> Void) throws {
        let monitor = try XCTUnwrap(fixture.controller.monitorForInteraction())
        for layout in [LayoutType.niri, .dwindle] {
            for orientation in [Monitor.Orientation.horizontal, .vertical] {
                var draft = fixture.settings.toExport()
                WelcomePreset.setLayout(layout, in: &draft)
                try fixture.settings.commitSettingsDraft(draft)
                fixture.settings.monitors.updateOrientationSettings(
                    MonitorOrientationSettings(
                        monitorName: monitor.name, monitorDisplayId: monitor.displayId, orientation: orientation
                    ), for: monitor
                )
                try check("\(layout) \(orientation)")
            }
        }
    }

    func testEveryFilmKeepsItsWindowsApartAndInsideTheDisplay() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let desk = CGRect(origin: .zero, size: TourScene.size)
        try inEveryLayout(fixture) { layout in
            for part in TourPart.allCases {
                let film = course(fixture).lesson(part).film
                XCTAssertFalse(film.shots.isEmpty, "\(layout) \(part)")
                XCTAssertTrue(film.shots.contains { $0.scene == film.peak }, "\(layout) \(part)")
                XCTAssertNotEqual(film.peak, film.opening, "\(layout) \(part)")
                for scene in [film.opening] + film.shots.map(\.scene) {
                    let areas = scene.displays.map { TourScene.area(of: $0) }
                    let tabbed = scene.tabs.map(\.frame)
                    let frames = scene.frames.values.filter { frame in
                        !tabbed.contains { $0.maxX < frame.minX && $0.minY == frame.minY && $0.height == frame.height }
                    }
                    for (index, frame) in frames.enumerated() {
                        let isInView = scene.displays.contains { $0.frame.intersects(frame) }
                        XCTAssertTrue(
                            !isInView || areas.contains { frame.minX >= $0.minX && frame.maxY <= $0.maxY },
                            "\(layout) \(part) \(frame)"
                        )
                        for other in frames.dropFirst(index + 1) {
                            XCTAssertFalse(frame.intersects(other), "\(layout) \(part)")
                        }
                    }
                    if let focused = scene.focused { XCTAssertNotNil(scene.frames[focused], "\(layout) \(part)") }
                    if let pointer = scene.pointer { XCTAssertTrue(desk.contains(pointer), "\(layout) \(part)") }
                }
            }
        }
    }

    func testTheLessonsFollowTheLayoutOfTheWorkspaceInView() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        var titles: Set<String> = []
        try inEveryLayout(fixture) { layout in
            let isColumns = WelcomeDisplay(
                try XCTUnwrap(fixture.controller.monitorForInteraction()),
                of: fixture.controller
            )
            .isScrolling
            XCTAssertEqual(isColumns, layout.hasPrefix("\(LayoutType.niri)"), layout)
            XCTAssertEqual(
                course(fixture).lesson(.columns).control,
                isColumns ? .settings(.visibleColumns) : nil,
                layout
            )
            titles.insert(course(fixture).title(.columns))
        }
        XCTAssertEqual(titles.count, 2)
    }

    func testTheKeysAreTheOnesInSettings() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let palette = try XCTUnwrap(fixture.settings.hotkeyBindings.first { $0.command == .openCommandPalette })
        XCTAssertEqual(course(fixture).lesson(.find).rows.first?.keys, palette.binding.caps)
        let own = KeyBinding(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey | controlKey))
        fixture.settings.updateBinding(for: palette.id, newBinding: own)
        XCTAssertEqual(course(fixture).lesson(.find).rows.first?.keys, ["Control", "Command", "P"])

        fixture.settings.hotkeysEnabled = false
        for part in [TourPart.together, .columns] {
            XCTAssertEqual(course(fixture).lesson(part).rows.compactMap(\.keys), [], "\(part)")
        }
    }

    func testOneSearchNeedsNoSecondKeyForCommands() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let palette = fixture.settings.commandPalette
        for isOn in [true, false] {
            palette.unifiedSearch = isOn
            let lesson = course(fixture).lesson(.find)
            XCTAssertEqual(lesson.rows.last?.keys == nil, isOn)
            XCTAssertEqual(lesson.film.opening.searchesAll, isOn)
            XCTAssertNil(lesson.control)
        }
        palette.searchedModes = [.applications]
        XCTAssertNil(course(fixture).lesson(.find).control)
        palette.unifiedSearch = true
        XCTAssertNotNil(course(fixture).lesson(.find).control)
        XCTAssertFalse(TourTrial.isAvailable(for: .find, on: fixture.controller))
        palette.disabledModes = palette.searchedModes
        XCTAssertNil(course(fixture).lesson(.find).control)
        XCTAssertTrue(TourTrial.isAvailable(for: .find, on: fixture.controller))
    }

    func testStackingFollowsTheDisplayAndItsSetting() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let monitor = try XCTUnwrap(fixture.controller.monitorForInteraction())
        for (orientation, arrows, line) in [
            (Monitor.Orientation.horizontal, ["←", "→"], "column"),
            (.vertical, ["↓", "↑"], "row")
        ] {
            fixture.settings.monitors.updateOrientationSettings(
                MonitorOrientationSettings(
                    monitorName: monitor.name, monitorDisplayId: monitor.displayId, orientation: orientation
                ), for: monitor
            )
            for stacks in [true, false] {
                fixture.settings.niri.moveWindowStacksIntoColumn = stacks
                let lesson = course(fixture).lesson(.together)
                XCTAssertTrue(lesson.text.contains(line), lesson.text)
                XCTAssertEqual(lesson.rows.first?.keys?.last, stacks ? arrows[0] : nil)
                XCTAssertEqual(lesson.rows.last?.keys?.last, arrows[1])
                XCTAssertEqual(lesson.control, stacks ? nil : .settings(.stackMoved))
            }
        }
    }

    func testWhatIsOffCanBeTurnedOnRightThere() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for isOn in [false, true] {
            fixture.settings.quakeTerminal.enabled = isOn
            fixture.settings.commandPalette.disabledModes = isOn ? [] : CommandPaletteMode.allCases
            XCTAssertEqual(
                course(fixture).lesson(.terminal).control, .settings(isOn ? .quakeAutoHide : .quakeOn)
            )
            XCTAssertEqual(course(fixture).lesson(.find).control == nil, isOn)
        }
    }

    func testTheTerminalStaysInViewWhileWindowsMoveUnlessItHides() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        try inEveryLayout(fixture) { layout in
            for hides in [false, true] {
                fixture.settings.quakeTerminal.autoHide = hides
                let shots = course(fixture).lesson(.terminal).film.shots
                let moves = zip(shots, shots.dropFirst()).filter { $0.scene.focused != $1.scene.focused }
                XCTAssertEqual(moves.isEmpty, hides, layout)
                XCTAssertEqual(shots.contains { $0.scene.displays[0].current > 0 }, !hides, layout)
                for (_, after) in moves {
                    guard case .terminal(_, staysOnTop: true) = after.scene.panel else {
                        XCTFail("\(layout) \(String(describing: after.scene.panel))")
                        continue
                    }
                }
            }
        }
    }

    func testTheTerminalStandsWhereItsSettingPutsIt() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let desk = CGRect(origin: .zero, size: TourScene.size).divided(atDistance: TourScene.menuBar, from: .minYEdge)
            .remainder
        for position in QuakeTerminalPosition.allCases {
            fixture.settings.quakeTerminal.position = position
            let frame = course(fixture).lesson(.terminal).film.opening.terminalFrame
            XCTAssertTrue(desk.contains(frame), "\(position)")
            XCTAssertEqual(frame.minY == desk.minY, position == .top, "\(position)")
            XCTAssertEqual(frame.maxY == desk.maxY, position == .bottom, "\(position)")
            XCTAssertEqual(frame.minX == desk.minX, position == .left, "\(position)")
            XCTAssertEqual(frame.maxX == desk.maxX, position == .right, "\(position)")
        }
    }

    func testAMenuThatIsOffCanBeTurnedOnRightThere() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        XCTAssertEqual(course(fixture).lesson(.menu).control, .tiles)
        fixture.settings.statusMenu.showControls = false
        XCTAssertEqual(course(fixture).lesson(.menu).control, .settings(.menuControls))
        fixture.settings.statusBar.enabled = false
        XCTAssertEqual(course(fixture).lesson(.menu).control, .settings(.statusItem))
    }

    func testTheSponsorsInTheTourTakeNoKeys() {
        func hasField(_ view: NSView) -> Bool {
            view is NSTextField || view.subviews.contains(where: hasField)
        }
        func takesKeys(_ content: some View) -> Bool {
            let view = NSHostingView(rootView: content)
            view.frame.size = TourScene.size
            view.layoutSubtreeIfNeeded()
            return hasField(view)
        }
        XCTAssertTrue(takesKeys(SettingsSearchBox(text: .constant("")) {}))
        XCTAssertFalse(takesKeys(TourSponsors(content: .init())))
    }

    func testTheSwitcherPlaysInTheChosenLook() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for look in WindowSwitcherLook.allCases {
            fixture.settings.windowSwitcher.look = look
            let looks = course(fixture).lesson(.switcher).film.shots.compactMap { shot -> WindowSwitcherLook? in
                if case let .switcher(look, _) = shot.scene.panel { look } else { nil }
            }
            XCTAssertEqual(Set(looks), [look])
        }
    }

    func testASwitcherWithoutKeysLeadsToItsSettings() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for isOn in [true, false] {
            fixture.settings.windowSwitcher.commandTab = .disabled
            fixture.settings.windowSwitcher.optionTab = isOn ? .allWorkspaces : .disabled
            let lesson = course(fixture).lesson(.switcher)
            XCTAssertEqual(lesson.rows.first?.keys, isOn ? ["Option", "Tab"] : nil)
            XCTAssertEqual(lesson.control == .switcher, isOn)
        }
    }

    func testAWindowBeyondTheTopEdgeLeavesTheMenuBarFree() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let bar = CGRect(x: 0, y: 0, width: TourScene.size.width, height: TourScene.menuBar)
        try inEveryLayout(fixture) { layout in
            for part in TourPart.allCases {
                let film = course(fixture).lesson(part).film
                for scene in [film.opening] + film.shots.map(\.scene) {
                    for frame in scene.frames.values where frame.intersects(bar) {
                        XCTAssertGreaterThan(
                            frame.maxY, TourScene.area(of: scene.displays[0]).minY, "\(layout) \(part)"
                        )
                    }
                }
            }
        }
    }

    func testAFilmPlaysToItsEndAndWaitsForThePerson() async {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        var holds: [Duration] = []
        let tour = tour(fixture, wait: { holds.append($0) })
        tour.play()
        let film = tour.lesson.film
        XCTAssertEqual(tour.scene, film.opening)
        XCTAssertEqual(tour.pace, .playing)
        await tour.playing?.value
        XCTAssertEqual(holds, [TourFilm.lead] + film.shots.map(\.hold))
        XCTAssertEqual(tour.scene, film.shots.last?.scene)
        XCTAssertEqual(tour.pace, .ended)
        XCTAssertEqual(tour.part, .find)
        XCTAssertEqual(tour.seen, [.find])
    }

    func testPauseStopsTheFilmWhereItIsAndItGoesOnFromThere() async {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        var holds: [Duration] = [], click: (@MainActor () -> Void)?
        let tour = tour(fixture, wait: { hold in
            holds.append(hold)
            if holds.count == 2, let now = click {
                click = nil
                now()
            }
        })
        click = { tour.togglePause() }
        tour.play()
        let film = tour.lesson.film
        await tour.playing?.value
        XCTAssertEqual(tour.pace, .paused)
        XCTAssertEqual(tour.scene, film.shots[0].scene)
        XCTAssertEqual(tour.seen, [])

        holds = []
        tour.togglePause()
        await tour.playing?.value
        XCTAssertEqual(holds, [.zero] + film.shots.dropFirst().map(\.hold))
        XCTAssertEqual(tour.pace, .ended)
        XCTAssertEqual(tour.seen, [.find])
    }

    func testNextLeavesAPlayingFilmBehind() async {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        var holds: [Duration] = [], click: (@MainActor () -> Void)?
        let tour = tour(fixture, wait: { hold in
            holds.append(hold)
            if holds.count == 2, let now = click {
                click = nil
                now()
            }
        })
        click = { tour.next() }
        tour.play()
        await tour.playing?.value
        XCTAssertEqual(tour.part, .together)
        XCTAssertEqual(tour.scene, tour.lesson.film.opening)
        await tour.playing?.value
        XCTAssertEqual(tour.scene, tour.lesson.film.shots.last?.scene)
        XCTAssertEqual(tour.seen, [.find, .together])
    }

    func testWithoutAnimationsNothingPlays() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.controller.motionPolicy.animationsEnabled = false
        let tour = tour(fixture)
        tour.play()
        XCTAssertNil(tour.playing)
        XCTAssertEqual(tour.pace, .ended)
        XCTAssertEqual(tour.seen, [.find])
    }

    func testARequiredTourGoesOnePartAtATimeAndAFreeOneAnywhere() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for isRequired in [true, false] {
            var finished = 0
            let tour = tour(fixture, isRequired: isRequired, finish: { finished += 1 })
            tour.show(.pins)
            XCTAssertEqual(tour.part, isRequired ? .find : .pins)
            tour.show(.find)
            for part in TourPart.allCases {
                XCTAssertEqual(tour.part, part)
                XCTAssertEqual(
                    TourPart.allCases.filter(tour.isOpen),
                    isRequired ? TourPart.allCases.filter { $0.rawValue <= part.rawValue } : TourPart.allCases
                )
                tour.next()
            }
            XCTAssertEqual(tour.seen, Set(TourPart.allCases))
            XCTAssertEqual(tour.isComplete, !isRequired)
            XCTAssertEqual(finished, isRequired ? 1 : 0)
            if !isRequired {
                tour.show(.terminal)
                XCTAssertFalse(tour.isComplete)
                tour.leave()
                XCTAssertEqual(finished, 1)
            }
        }
    }

    func testSetupLeadsThroughTheTourAndCannotBeLeftInIt() throws {
        for (reason, isQuick) in [(WelcomeReason.firstRun, false), (.firstRun, true), (.reopened, false)] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            let flow: WelcomeFlow
            if reason == .firstRun {
                flow = fixture.begin()
            } else {
                fixture.welcome.show(settings: fixture.settings, controller: fixture.controller) {}
                flow = try XCTUnwrap(fixture.welcome.flow)
            }
            if isQuick {
                flow.use(flow.quickPreset)
                flow.arrangeWindows()
            } else {
                flow.arrange(.scrolling)
                while flow.step.isOnDesktop { flow.next() }
            }
            XCTAssertEqual(flow.step, .tour)
            let window = try XCTUnwrap(fixture.shown.last { !($0 is NSPanel) })
            try fixture.assertTheWindowFitsItsPage()
            let tour = try XCTUnwrap(fixture.welcome.session?.tour)
            XCTAssertEqual(tour.isRequired, reason == .firstRun)
            XCTAssertEqual(window.standardWindowButton(.closeButton)?.isHidden, reason == .firstRun)
            if reason == .firstRun {
                XCTAssertFalse(fixture.welcome.windowShouldClose(window))
                XCTAssertTrue(fixture.welcome.isVisible)
                XCTAssertEqual(flow.step, .tour)
            }
            for _ in TourPart.allCases { try fixture.pressMainButton() }
            if tour.isComplete { try fixture.pressMainButton() }
            XCTAssertEqual(flow.step, .read)
            XCTAssertNil(fixture.welcome.session)
            XCTAssertEqual(window.standardWindowButton(.closeButton)?.isHidden, false)
        }
    }

    func testSkippingTheSetupSkipsTheTour() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.begin().skip()
        XCTAssertFalse(fixture.welcome.isVisible)
        XCTAssertNil(fixture.welcome.session)
    }

    func testTurningOverviewOffWhilePracticingItStillLeadsToTheTour() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let flow = fixture.begin()
        flow.arrange(.scrolling)
        while flow.step != .overview { flow.next() }
        fixture.settings.overview.enabled = false
        flow.endPractice()
        XCTAssertEqual(flow.step, .tour)
    }

    func testUndoSetupChangesTakesBackWhatWasChosenInTheTourAndNothingElse() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let settings = fixture.settings, before = settings.toExport()
        let flow = fixture.begin()
        flow.arrange(.scrolling)
        while flow.step.isOnDesktop { flow.next() }
        let tour = try XCTUnwrap(fixture.welcome.session?.tour)
        let context = SettingsControlContext(settings: settings, controller: fixture.controller, undo: tour.undo)
        guard case let .toggle(isOn) = context.value(of: .switcherOn),
              case let .choice(look, _) = context.value(of: .switcherLook),
              case let .columns(columns) = context.value(of: .visibleColumns)
        else { return XCTFail("The tour's controls are gone") }
        context.control(.switcherOn).choose(!isOn.value, in: isOn)
        context.control(.switcherLook).choose(look.value + 1, in: look)
        context.control(.visibleColumns).choose(columns.value + 1, in: columns)
        let tiles = context.everywhere(settings.statusMenu, \.tiles, field: .init(.statusMenuTiles))
        context.commit(Array(tiles.value.dropFirst()), to: tiles)
        let editor = SettingsWorkspaceEditor(context: context)
        let workspace = try XCTUnwrap(editor.workspaces.first)
        editor.rename(workspace, to: "Writing")
        editor.move(workspace, to: .secondary)
        settings.windowSwitcher.showFooter.toggle()

        while flow.step == .tour { tour.next() }
        XCTAssertEqual(flow.setup?.canUndo, true)
        flow.undoSetup()
        let after = settings.toExport()
        XCTAssertEqual(after.niri.visibleContainerCount, before.niri.visibleContainerCount)
        XCTAssertEqual(after.niri.fitToVisibleContainerCount, before.niri.fitToVisibleContainerCount)
        XCTAssertEqual(after.windowSwitcher.enabled, before.windowSwitcher.enabled)
        XCTAssertEqual(after.windowSwitcher.look, before.windowSwitcher.look)
        XCTAssertEqual(after.workspaceConfigurations, before.workspaceConfigurations)
        XCTAssertEqual(after.statusMenu.tiles, before.statusMenu.tiles)
        XCTAssertNotEqual(after.windowSwitcher.showFooter, before.windowSwitcher.showFooter)
    }

    func testOnlyOneTourIsOpenAtATime() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.explore.show(fixture.controller)
        XCTAssertNotNil(fixture.explore.session)
        fixture.welcome.show(settings: fixture.settings, controller: fixture.controller) {}
        XCTAssertNil(fixture.explore.session)

        let flow = try XCTUnwrap(fixture.welcome.flow)
        flow.arrange(.scrolling)
        while flow.step.isOnDesktop { flow.next() }
        let session = try XCTUnwrap(fixture.welcome.session)
        session.tryOut(.together)
        XCTAssertNotNil(session.trial)
        fixture.explore.show(fixture.controller)
        XCTAssertNil(fixture.explore.session)
        XCTAssertNil(session.trial)
        XCTAssertEqual(fixture.shown.last?.title, "Welcome to OmniWM")
        XCTAssertEqual(flow.step, .tour)
    }

    func testATrialUsesADisplayThatIsStillThere() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let all = fixture.controller.workspaceManager.monitors
        let gone = try XCTUnwrap(fixture.controller.monitorForInteraction())
        let other = Monitor(
            id: .init(displayId: .max), displayId: .max, frame: gone.frame.offsetBy(dx: gone.frame.width, dy: 0),
            visibleFrame: gone.visibleFrame.offsetBy(dx: gone.frame.width, dy: 0), hasNotch: false, name: "Other"
        )
        fixture.controller.workspaceManager.applyMonitorConfigurationChange(all + [other])
        let flow = fixture.begin()
        flow.arrange(.scrolling)
        flow.endPractice()
        fixture.controller.workspaceManager.applyMonitorConfigurationChange([other])
        let session = try XCTUnwrap(fixture.welcome.session)
        session.tryOut(.together)
        XCTAssertEqual(session.trial?.display.monitor.id, other.id)
        XCTAssertEqual(session.trial?.display.isConnected, true)
    }

    func testTheExploreWindowStartsFromTheBeginningEachTime() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        for _ in 0 ..< 2 {
            fixture.explore.show(fixture.controller)
            XCTAssertEqual(fixture.shown.last?.title, "Explore OmniWM")
            let tour = try XCTUnwrap(fixture.explore.session?.tour)
            XCTAssertFalse(tour.isRequired)
            XCTAssertEqual(tour.part, .find)
            tour.next()
            tour.leave()
            XCTAssertNil(fixture.explore.session)
        }
    }

    func testEveryPartFitsThePage() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        try inEveryLayout(fixture) { layout in
            for isOn in [true, false] {
                fixture.settings.windowSwitcher.enabled = isOn
                fixture.settings.quakeTerminal.enabled = isOn
                fixture.settings.workspaceBar.enabled = isOn
                fixture.settings.statusMenu.showControls = isOn
                fixture.settings.niri.moveWindowStacksIntoColumn = isOn
                fixture.settings.commandPalette.disabledModes = isOn ? [] : CommandPaletteMode.allCases
                let tour = tour(fixture)
                let page = TourPage(tour: tour, open: { _ in }, canTry: { _ in true }, tryOut: { _ in })
                for part in TourPart.allCases {
                    tour.show(part)
                    let height = NSHostingView(rootView: page.lesson(tour.lesson).frame(width: TourPage.lessonWidth))
                        .fittingSize.height
                    XCTAssertLessThanOrEqual(height, TourPage.size.height, "\(layout) \(part) \(isOn)")
                }
                tour.stop()
            }
        }
    }
}
