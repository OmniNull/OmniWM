// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class TourWidgetsTests: XCTestCase {
    private struct Desk: View {
        let tour: TourModel

        var body: some View {
            TourDesk(scene: tour.scene, ready: false, change: tour.take).transaction { $0.animation = nil }
        }
    }

    @MainActor
    private final class Fixture {
        let base = WelcomeFixture()
        let tour: TourModel
        let window: NSWindow

        init(showsPage: Bool = false, wait: @escaping @MainActor (Duration) async throws -> Void = { _ in }) {
            let controller = base.controller
            tour = TourModel(
                controller: controller, monitor: { controller.monitorForInteraction() }, wait: wait, finish: {}
            )
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: showsPage ? TourPage.size : TourScene.size),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.contentView = showsPage
                ? NSHostingView(rootView: TourPage(
                    tour: tour, open: { _ in }, canTry: { _ in false }, tryOut: { _ in }
                )) : NSHostingView(rootView: Desk(tour: tour))
            let left = NSScreen.screens.map(\.frame.minX).min() ?? 0
            window.setFrameOrigin(CGPoint(x: left - 2 * window.frame.width, y: window.frame.minY))
            window.orderBack(nil)
        }

        func close() {
            tour.stop()
            window.close()
            base.cleanup()
        }

        var content: TourWidgets.Content? {
            if case let .widgets(content) = tour.scene.panel { content } else { nil }
        }

        func watch() async {
            tour.show(.widgets)
            await tour.playing?.value
            await display()
        }

        func display() async {
            await withCheckedContinuation { continuation in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                CATransaction.setCompletionBlock { continuation.resume() }
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.commit()
                CATransaction.flush()
            }
        }

        func send(_ type: NSEvent.EventType, at point: CGPoint) async throws {
            try window.sendEvent(XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: point.x, y: TourScene.size.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            )))
            await display()
        }

        func click(_ point: CGPoint) async throws {
            try await send(.leftMouseDown, at: point)
            try await send(.leftMouseUp, at: point)
        }
    }

    private func slot(_ name: String, in content: TourWidgets.Content) throws -> TourWidgets.Slot {
        try XCTUnwrap(TourWidgets.slots(of: content).first { $0.id == name })
    }

    func testAWidgetInThePictureFollowsTheMouseAndStaysWhereItIsDropped() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        await fixture.watch()
        let before = try XCTUnwrap(fixture.content)
        let start = try slot("clock", in: before).frame.center
        let end = try CGPoint(
            x: (slot("workspaces", in: before).frame.maxX + slot("media", in: before).frame.minX) / 2, y: start.y
        )
        try await fixture.send(.leftMouseDown, at: start)
        XCTAssertNil(fixture.content?.lift)
        for point in try [slot("weather", in: before).frame.center, end] {
            try await fixture.send(.leftMouseDragged, at: point)
            XCTAssertEqual(fixture.content?.lift?.name, "clock")
            XCTAssertEqual(fixture.content?.lift?.point, point)
            XCTAssertEqual(fixture.content?.order, before.order)
        }
        XCTAssertNil(fixture.tour.scene.caption)
        try await fixture.send(.leftMouseUp, at: end)
        XCTAssertNil(fixture.content?.lift)
        XCTAssertEqual(fixture.content?.order[.center], ["clock"])
        XCTAssertEqual(fixture.content?.order[.trailing], before.order[.trailing].filter { $0 != "clock" })
    }

    func testAWidgetDroppedBesideTheBarGoesBack() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        await fixture.watch()
        let before = try XCTUnwrap(fixture.content)
        try await fixture.send(.leftMouseDown, at: slot("clock", in: before).frame.center)
        let away = CGPoint(x: TourScene.size.width / 2, y: TourScene.size.height - TourWidgets.bar.height)
        try await fixture.send(.leftMouseDragged, at: away)
        XCTAssertNotNil(fixture.content?.lift)
        XCTAssertNil(fixture.content?.lift?.place)
        try await fixture.send(.leftMouseUp, at: away)
        XCTAssertEqual(fixture.content, before)
    }

    func testMinusAndPlusInThePictureWorkAndUndoTakesTheLastOneBack() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        await fixture.watch()
        let before = try XCTUnwrap(fixture.content)
        try await fixture.click(TourWidgets.minus(of: slot("weather", in: before)).center)
        let without = try XCTUnwrap(fixture.content)
        XCTAssertNil(without.order.place(of: "weather"))
        try await fixture.click(TourWidgetsPanel.plus(of: "weather", in: without))
        var with = try XCTUnwrap(fixture.content)
        XCTAssertEqual(with.order.place(of: "weather"), BarPlace(lane: .trailing, index: 1))
        with.takeBack()
        XCTAssertEqual(with.order, without.order)
        XCTAssertNil(with.undo)
    }

    func testTakingAWidgetStopsTheFilmAndPlayAgainBringsItBack() async throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        var taken: TourWidgets.Content?
        var tour: TourModel?
        tour = TourModel(
            controller: fixture.controller, monitor: { fixture.controller.monitorForInteraction() },
            wait: { _ in
                guard taken == nil, case var .widgets(content) = tour?.scene.panel, content.isEditing else { return }
                content.remove("weather")
                taken = content
                tour?.take(content)
            }, finish: {}
        )
        let model = try XCTUnwrap(tour)
        model.show(.widgets)
        await model.playing?.value
        XCTAssertEqual(model.scene.panel, try .widgets(XCTUnwrap(taken)))
        XCTAssertEqual(model.pace, .ended)
        XCTAssertNil(model.scene.pointer)
        XCTAssertTrue(model.seen.contains(.widgets))
        model.togglePause()
        XCTAssertEqual(model.scene, model.lesson.film.opening)
        model.stop()
        tour = nil
    }

    func testTheFilmShowsWhatTheRealEditorWouldDo() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let film = TourCourse(controller: fixture.controller, monitor: fixture.controller.monitorForInteraction())
            .lesson(.widgets).film
        let contents = ([film.opening] + film.shots.map(\.scene)).compactMap { scene -> TourWidgets.Content? in
            if case let .widgets(content) = scene.panel { content } else { nil }
        }
        XCTAssertEqual(contents.count, film.shots.count + 1)
        for (before, after) in zip(contents, contents.dropFirst()) {
            guard let lift = before.lift, after.lift == nil else { continue }
            XCTAssertEqual(after.order.place(of: lift.name), lift.place)
            XCTAssertNotEqual(after.order, before.order)
        }
        XCTAssertGreaterThan(Set(contents.compactMap { $0.lift?.place?.index }).count, 1)
        for content in contents {
            let frames = TourWidgets.slots(of: content).map(\.frame)
            for (index, frame) in frames.enumerated() {
                XCTAssertTrue(TourWidgets.bar.contains(frame))
                for other in frames.dropFirst(index + 1) { XCTAssertFalse(frame.intersects(other)) }
            }
        }
    }

    func testSeveralNewWidgetsStandInTheOrderTheyWereAdded() {
        let names = TourWidgets.names, added = TourWidgetsPanel.names
        var content = TourWidgets.Content(BarOrder(leading: [], trailing: names))
        for name in added {
            XCTAssertEqual(content.insertion, names.first.map { "Before \(ShellBarLayout.title(of: $0))" })
            content.add(name)
        }
        XCTAssertEqual(content.order[.trailing], added + names)
    }

    func testThePanelWithEveryWidgetStaysOnTheDesk() {
        var content = TourWidgets.Content(BarOrder(leading: [], trailing: TourWidgets.names))
        content.isEditing = true
        for name in TourWidgets.names { content.remove(name) }
        XCTAssertTrue(CGRect(origin: .zero, size: TourScene.size).contains(TourWidgetsPanel.frame(of: content)))
    }

    func testWithoutAnimationsTheSampleIsThereToTryAtOnce() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.controller.motionPolicy.animationsEnabled = false
        let tour = TourModel(
            controller: fixture.controller, monitor: { fixture.controller.monitorForInteraction() }, finish: {}
        )
        tour.show(.widgets)
        guard case var .widgets(content) = tour.scene.panel else { return XCTFail("No sample") }
        XCTAssertTrue(content.isEditing)
        content.remove("clock")
        tour.take(content)
        XCTAssertEqual(tour.scene.panel, .widgets(content))
        tour.togglePause()
        XCTAssertNotEqual(tour.scene.panel, .widgets(content))
    }

    func testTurningAnimationsOffStopsARunningFilm() async {
        let fixture = Fixture(showsPage: true, wait: { _ in throw CancellationError() })
        defer { fixture.close() }
        await fixture.watch()
        XCTAssertEqual(fixture.tour.pace, .playing)
        XCTAssertEqual(fixture.content?.isEditing, false)
        fixture.base.controller.motionPolicy.animationsEnabled = false
        await fixture.display()
        XCTAssertEqual(fixture.tour.pace, .ended)
        XCTAssertEqual(fixture.content?.isEditing, true)
    }

    func testEveryWidgetOfTheSampleFitsOnItsBar() {
        var content = TourWidgets.Content(BarOrder(leading: [], trailing: TourWidgets.names))
        for name in TourWidgetsPanel.names { content.add(name) }
        for lane in ShellLane.allCases {
            var order = content.order
            for name in TourWidgets.names + TourWidgetsPanel
                .names { order.put(name, at: BarPlace(lane: lane, index: 0)) }
            let frames = TourWidgets.slots(of: .init(order)).map(\.frame)
            XCTAssertEqual(frames.count, TourWidgets.names.count + TourWidgetsPanel.names.count)
            XCTAssertTrue(frames.allSatisfy(TourWidgets.bar.contains), "\(lane)")
        }
    }

    func testABarThatIsOffCanBeTurnedOnRightThere() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let course = TourCourse(
            controller: fixture.controller, monitor: fixture.controller.monitorForInteraction()
        )
        for isOn in [false, true] {
            fixture.settings.workspaceBar.enabled = isOn
            XCTAssertEqual(
                course.lesson(.widgets).control, isOn ? .open("Edit My Bar…", .bar) : .settings(.barOn)
            )
        }
    }
}
