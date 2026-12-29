// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon.HIToolbox
import IOSurface
@testable import OmniWM
import XCTest

@MainActor
final class NiriSlidePresentationTests: XCTestCase {
    private static let display: CGDirectDisplayID = 1
    private static let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private static let gap: CGFloat = 20
    private static let tile = CGSize(width: (area.width - 3 * gap) / 2, height: area.height - 2 * gap)
    private static let left = WindowToken(pid: 100, windowId: 200)
    private static let right = WindowToken(pid: 100, windowId: 201)
    private static let next = WindowToken(pid: 101, windowId: 202)
    private static let float = WindowToken(pid: 102, windowId: 203)
    private static let column = tile.width + gap

    @MainActor
    private final class Feed {
        let token: WindowToken
        let onFrame: @MainActor (OverviewPreviewFrame) -> Void
        let onEnd: @MainActor () -> Void

        init(
            _ token: WindowToken, onFrame: @escaping @MainActor (OverviewPreviewFrame) -> Void,
            onEnd: @escaping @MainActor () -> Void
        ) {
            self.token = token
            self.onFrame = onFrame
            self.onEnd = onEnd
        }
    }

    private struct WeakFeed {
        weak var feed: Feed?
    }

    @MainActor
    private final class World {
        var scene: NiriSlideScene?
        var order: [OnScreenWindow]? = []
        var uncapturable: Set<WindowToken> = []
        var started: [WindowToken] = []
        var feeds: [WeakFeed] = []
        var frames: [UInt32: CGRect] = [:]
        var modifiers: NSEvent.ModifierFlags = []
        var motion = NiriSlideMotion.live
        var endedMotions: [WorkspaceDescriptor.ID] = []
        var placeUnderFingers: @MainActor () -> Void = {}
        var orderGate: ManualSleeper?
        let sleeper = ManualSleeper()

        var running: [Feed] {
            feeds.compactMap(\.feed)
        }

        func deliver(_ picture: OverviewPreviewFrame) {
            for feed in running where !uncapturable.contains(feed.token) { feed.onFrame(picture) }
        }
    }

    private struct Fixture {
        let slides: NiriSlidePresentation
        let world: World
        let workspace: WorkspaceDescriptor.ID
        let monitor: Monitor
        let controller: WMController
        let picture: OverviewPreviewFrame
    }

    private static func frame(_ index: Int, scrolledBy offset: CGFloat = 0) -> CGRect {
        CGRect(origin: CGPoint(x: gap + CGFloat(index) * column - offset, y: gap), size: tile)
    }

    private func image(_ size: CGSize) throws -> CGImage {
        let (width, height) = WorkspaceSwipeDisplaySnapshot.pixelSize(of: CGRect(origin: .zero, size: size), scale: 1)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }

    private static func picture(at scale: CGFloat = 1) throws -> OverviewPreviewFrame {
        let pixels = NiriSlideStrip.pixelSize(of: tile, scale: scale)
        let surface = try XCTUnwrap(IOSurface(properties: [
            .width: Int(pixels.width), .height: Int(pixels.height), .bytesPerElement: MemoryLayout<UInt32>.size,
            .pixelFormat: kCVPixelFormatType_32BGRA
        ]))
        return try XCTUnwrap(OverviewPreviewFrame(
            surface: surface, windowSize: tile, windowRect: CGRect(origin: .zero, size: pixels)
        ))
    }

    private func onScreen(_ token: WindowToken, _ frame: CGRect, pid: pid_t? = nil) -> OnScreenWindow {
        let bounds = ScreenCoordinateSpace.toWindowServer(rect: frame)
        return OnScreenWindow(
            id: UInt32(token.windowId),
            pid: pid ?? token.pid,
            level: 0,
            bounds: bounds,
            frame: bounds
        )
    }

    private func scene(
        in workspace: WorkspaceDescriptor.ID, monitor: Monitor, floating: [WindowToken] = [], tabs: Bool = false,
        scale: CGFloat = 1, beyond: [WindowToken] = [], nextIsTabbed: Bool = false
    ) -> NiriSlideScene {
        NiriSlideScene(
            workspaceId: workspace, monitor: monitor, area: Self.area, scale: scale,
            tiles: [
                .init(token: Self.left, size: Self.tile, isVisible: true, isTabbed: tabs),
                .init(token: Self.right, size: Self.tile, isVisible: true, isTabbed: false),
                .init(token: Self.next, size: Self.tile, isVisible: false, isTabbed: nextIsTabbed)
            ] + beyond.map { .init(token: $0, size: Self.tile, isVisible: false, isTabbed: false) },
            floating: floating
        )
    }

    private func fixture(
        floating: [WindowToken] = [], tabs: Bool = false, scale: CGFloat = 1
    ) throws -> Fixture {
        let root = TestTemporaryDirectory.make()
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        let controller = WMController(settings: settings)
        let monitor = Monitor(
            id: .init(displayId: Self.display), displayId: Self.display, frame: Self.area, visibleFrame: Self.area,
            hasNotch: false, name: "Slide test"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id)
        let world = World()
        world.scene = scene(in: workspace, monitor: monitor, floating: floating, tabs: tabs, scale: scale)
        world.order = [onScreen(Self.left, Self.frame(0)), onScreen(Self.right, Self.frame(1))]
        let wallpaper = try image(Self.area.size)
        let picture = try Self.picture()
        let slides = NiriSlidePresentation(controller: controller, backend: .init(
            scene: { _, _ in world.scene }, orderIn: { _ in }, canCapture: { true },
            windowOrder: { _ in
                try? await world.orderGate?.sleep(for: .zero)
                return world.order
            }, wallpaper: { _ in wallpaper },
            feed: { token, _, _, onFrame, onEnd in
                let feed = Feed(token, onFrame: onFrame, onEnd: onEnd)
                world.started.append(token)
                world.feeds.append(WeakFeed(feed: feed))
                return feed
            },
            windowInfo: { ids in
                world.frames.filter { ids.contains($0.key) }.mapValues { frame in
                    WindowServerInfo(id: 0, pid: 0, level: 0, frame: ScreenCoordinateSpace.toWindowServer(rect: frame))
                }
            },
            motion: { _, _ in world.motion },
            endMotion: { world.endedMotions.append($1) },
            placeUnderFingers: { _, _ in
                world.placeUnderFingers()
                return true
            },
            modifiers: { world.modifiers }, sleep: { try await world.sleeper.sleep(for: $0) }
        ))
        addTeardownBlock { @MainActor in withExtendedLifetime(controller) { slides.endAll() } }
        return Fixture(
            slides: slides, world: world, workspace: workspace, monitor: monitor, controller: controller,
            picture: picture
        )
    }

    private enum Moment { case start, tick, end }

    private func plan(
        _ frames: [(WindowToken, CGRect)], in workspace: WorkspaceDescriptor.ID, monitor: Monitor,
        at moment: Moment = .tick
    ) -> WorkspaceLayoutPlan {
        var diff = WorkspaceLayoutDiff()
        diff.frameChanges = frames.map { LayoutFrameChange(
            token: $0.0,
            frame: $0.1,
            components: .position,
            forceApply: false
        ) }
        return WorkspaceLayoutPlan(
            workspaceId: workspace, monitor: snapshot(of: monitor),
            sessionPatch: WorkspaceSessionPatch(workspaceId: workspace), diff: diff,
            isAnimationTick: moment == .tick, isSlideInFlight: moment == .start
        )
    }

    private func snapshot(of monitor: Monitor) -> LayoutMonitorSnapshot {
        LayoutMonitorSnapshot(
            monitorId: monitor.id, displayId: monitor.displayId, frame: monitor.frame,
            visibleFrame: monitor.visibleFrame, workingFrame: monitor.visibleFrame,
            fullscreenLayoutFrame: monitor.visibleFrame, scale: 1, orientation: .horizontal
        )
    }

    private func strip(scrolledBy offset: CGFloat) -> [(WindowToken, CGRect)] {
        [Self.left, Self.right, Self.next].enumerated().map { ($1, Self.frame($0, scrolledBy: offset)) }
            .filter { $0.1.intersects(Self.area) }
    }

    private func armed(_ fixture: Fixture) async throws -> NiriSlideSession {
        fixture.slides.fingersArmed(on: Self.display)
        let session = try XCTUnwrap(fixture.slides.sessions[Self.display])
        await session.survey?.value
        fixture.world.deliver(fixture.picture)
        return session
    }

    private func survey(_ fixture: Fixture, _ session: NiriSlideSession) async {
        fixture.slides.survey(Self.display)
        await session.survey?.value
    }

    @discardableResult
    private func follow(
        _ frames: [(WindowToken, CGRect)], _ fixture: Fixture, at moment: Moment = .tick
    ) -> NiriSlidePresentation.Step {
        fixture.slides.follow(plan(frames, in: fixture.workspace, monitor: fixture.monitor, at: moment))
    }

    private func goFirst(_ frames: [(WindowToken, CGRect)], _ fixture: Fixture) -> Bool {
        fixture.slides.windowsGoFirst(to: plan(frames, in: fixture.workspace, monitor: fixture.monitor, at: .end))
    }

    private func shownFrames(_ session: NiriSlideSession) -> [CGRect] {
        (session.panel.content.sublayers ?? []).filter { !$0.isHidden }
            .map { CGRect(origin: $0.position, size: $0.bounds.size) }.sorted { $0.minX < $1.minX }
    }

    private func picturesOnLayers(_ session: NiriSlideSession) -> [ObjectIdentifier] {
        (session.panel.content.sublayers ?? []).flatMap { $0.sublayers ?? [] }
            .compactMap { ($0.contents as? IOSurface).map(ObjectIdentifier.init) }
    }

    private func place(_ frames: [(WindowToken, CGRect)], in world: World) {
        world.frames = Dictionary(uniqueKeysWithValues: frames.map { (UInt32($0.0.windowId), $0.1) })
    }

    func testPicturesFollowEveryPlannedFrame() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        XCTAssertFalse(session.panel.isRevealed)
        for offset in [0, Self.column / 3, Self.column] {
            let planned = strip(scrolledBy: offset)
            follow(planned, fixture)
            XCTAssertTrue(session.panel.isRevealed)
            XCTAssertEqual(shownFrames(session), planned.map(\.1))
        }
    }

    func testASlideWithoutAPictureStaysOnRealWindowsUntilItEnds() async throws {
        let fixture = try fixture()
        fixture.world.uncapturable = [Self.right]
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertFalse(session.panel.isRevealed)
        fixture.world.uncapturable = []
        fixture.world.deliver(fixture.picture)
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertFalse(session.panel.isRevealed)
        follow(strip(scrolledBy: Self.column), fixture, at: .end)
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertTrue(session.panel.isRevealed)
    }

    func testAChangedSizeUncoversTheWindows() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
        let wider = Self.frame(0).insetBy(dx: -NiriSlideStrip.sizeTolerance * 2, dy: 0)
        follow([(Self.left, wider), (Self.right, Self.frame(1))], fixture)
        XCTAssertFalse(session.panel.isRevealed)
        XCTAssertEqual(session.phase, .native)
    }

    func testTabsAndUnknownWindowsShowRealWindows() async throws {
        let tabbed = try fixture(tabs: true)
        let tabSession = try await armed(tabbed)
        follow(strip(scrolledBy: 0), tabbed)
        XCTAssertFalse(tabSession.panel.isRevealed)

        let covered = try fixture()
        covered.world.order?.insert(onScreen(Self.float, Self.frame(0)), at: 0)
        let coveredSession = try await armed(covered)
        follow(strip(scrolledBy: 0), covered)
        XCTAssertFalse(coveredSession.panel.isRevealed)
    }

    func testAFloatingWindowStaysInPlaceAboveTheColumns() async throws {
        let fixture = try fixture(floating: [Self.float])
        fixture.world.order?.insert(onScreen(Self.float, Self.frame(0)), at: 0)
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertTrue(session.panel.isRevealed)
        XCTAssertTrue(shownFrames(session).contains(Self.frame(0)))
        let layers = try XCTUnwrap(session.panel.content.sublayers).filter { !$0.isHidden }
        let floating = try XCTUnwrap(
            layers
                .first { CGRect(origin: $0.position, size: $0.bounds.size) == Self.frame(0) }
        )
        XCTAssertTrue(layers.allSatisfy { $0 === floating || $0.zPosition < floating.zPosition })
    }

    func testAFloatingWindowBetweenColumnsShowsRealWindows() async throws {
        let fixture = try fixture(floating: [Self.float])
        fixture.world.order?.insert(onScreen(Self.float, Self.frame(0)), at: 1)
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testLandingWaitsForArrivingAndLeavingWindows() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        let final = strip(scrolledBy: Self.column)
        place(strip(scrolledBy: Self.column / 2), in: fixture.world)
        follow(final, fixture, at: .end)
        await session.readback?.value
        XCTAssertTrue(session.panel.isRevealed)

        place(final + [(Self.left, Self.frame(0))], in: fixture.world)
        fixture.slides.windowFrameChanged(UInt32(Self.next.windowId))
        await session.readback?.value
        XCTAssertTrue(session.panel.isRevealed)

        place(final + [(Self.left, Self.frame(0, scrolledBy: Self.column))], in: fixture.world)
        fixture.slides.windowFrameChanged(UInt32(Self.left.windowId))
        await session.readback?.value
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testLandingEndsWhenAWindowNeverArrives() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        follow(strip(scrolledBy: Self.column), fixture, at: .end)
        await fixture.world.sleeper.waitForPendingSleeps(1)
        XCTAssertEqual(fixture.world.sleeper.requestedDurations, [WorkspaceSwipePresentation.handoffTimeout])
        XCTAssertTrue(session.panel.isRevealed)
        fixture.world.sleeper.resumeNext()
        await session.deadline?.value
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testANewSlideDuringLandingKeepsThePictures() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        follow(strip(scrolledBy: Self.column), fixture, at: .end)
        XCTAssertEqual(session.phase, .landing)
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertEqual(session.phase, .sliding)
        XCTAssertTrue(session.panel.isRevealed)
    }

    func testAMotionThatStopsWithoutAFinalLayoutStillLands() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        fixture.slides.motionEnded(on: Self.display)
        XCTAssertEqual(session.phase, .landing)
    }

    func testRestingFingersLandAndMovingOnesDoNot() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        let start: TimeInterval = 0
        fixture.slides.fingersReported(moved: true, at: start)
        follow(strip(scrolledBy: 0), fixture)
        fixture.slides.fingersReported(moved: false, at: start + NiriSlidePresentation.restDuration / 2)
        XCTAssertEqual(session.phase, .sliding)
        fixture.slides.fingersReported(moved: false, at: start + NiriSlidePresentation.restDuration)
        XCTAssertEqual(session.phase, .landing)
    }

    func testClicksFollowAFloatingWindowAndTheFocusWithoutANewLayout() async throws {
        let fixture = try fixture(floating: [Self.float])
        let tiles = try XCTUnwrap(fixture.world.order)
        fixture.world.order = [onScreen(Self.float, Self.frame(0))] + tiles
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        let pictured = fixture.controller.mouseEventHandler.inputTapThread.picturedWindows
        func place(of token: WindowToken) throws -> PicturedWindows.Place {
            try XCTUnwrap(pictured.shown.places.first { Int($0.windowId) == token.windowId })
        }
        fixture.world.order = [onScreen(Self.float, Self.frame(1))] + tiles
        await survey(fixture, session)
        XCTAssertTrue(session.panel.isRevealed)
        XCTAssertEqual(try place(of: Self.float).frame, ScreenCoordinateSpace.toWindowServer(rect: Self.frame(1)))
        for token in [Self.left, Self.right] {
            _ = fixture.controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(token.pid), windowId: token.windowId),
                pid: token.pid, windowId: token.windowId, to: fixture.workspace
            )
        }
        for focused in [Self.left, Self.right] {
            XCTAssertTrue(fixture.controller.workspaceManager.setManagedFocus(
                focused, in: fixture.workspace, onMonitor: fixture.monitor.id
            ))
            fixture.slides.focusChanged()
            let other = focused == Self.left ? Self.right : Self.left
            XCTAssertGreaterThan(try place(of: focused).height, try place(of: other).height)
        }
    }

    func testRealWindowsGoFirstOnceThePicturesCoverThem() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        fixture.world.motion = .toRest
        let final = strip(scrolledBy: Self.column)
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture, at: .start), .windowsMayGoFirst)
        XCTAssertTrue(session.panel.isRevealed)
        XCTAssertTrue(goFirst(final, fixture))
        XCTAssertEqual(follow(strip(scrolledBy: Self.column / 2), fixture), .movePictures)
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture, at: .start), .windowsMayGoFirst)
        XCTAssertTrue(goFirst(final, fixture))
        XCTAssertEqual(follow(final, fixture, at: .end), .moveWindows)
        XCTAssertEqual(session.phase, .landing)
    }

    func testRealWindowsFollowUntilTheOneComingInHasAPicture() async throws {
        let fixture = try fixture()
        fixture.world.uncapturable = [Self.next]
        _ = try await armed(fixture)
        fixture.world.motion = .toRest
        let final = strip(scrolledBy: Self.column)
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture, at: .start), .windowsMayGoFirst)
        XCTAssertFalse(goFirst(final, fixture))
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture), .moveWindows)
        fixture.world.uncapturable = []
        fixture.world.deliver(fixture.picture)
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture), .windowsMayGoFirst)
        XCTAssertTrue(goFirst(final, fixture))
        XCTAssertEqual(follow(strip(scrolledBy: Self.column / 2), fixture), .movePictures)
    }

    func testWindowsFollowAMotionWithoutAKnownEnd() async throws {
        let fixture = try fixture()
        _ = try await armed(fixture)
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture, at: .start), .moveWindows)
        XCTAssertEqual(follow(strip(scrolledBy: Self.column / 2), fixture), .moveWindows)
    }

    func testWindowsMoveUnderRestingFingersOnly() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        fixture.world.motion = .fingers
        let start: TimeInterval = 0
        fixture.slides.fingersReported(moved: true, at: start)
        XCTAssertEqual(follow(strip(scrolledBy: 0), fixture), .movePictures)
        XCTAssertEqual(follow(strip(scrolledBy: Self.column / 2), fixture), .movePictures)
        var placed: NiriSlidePresentation.Step?
        fixture.world.placeUnderFingers = { placed = self.follow(self.strip(scrolledBy: Self.column / 2), fixture) }
        fixture.slides.fingersReported(moved: false, at: start + NiriSlidePresentation.restDuration)
        XCTAssertEqual(placed, .moveWindows)
        XCTAssertEqual(session.phase, .landing)
        XCTAssertEqual(follow(strip(scrolledBy: Self.column), fixture), .movePictures)
        fixture.world.motion = .toRest
        XCTAssertEqual(follow(strip(scrolledBy: Self.column), fixture), .windowsMayGoFirst)
    }

    func testUncoveringWindowsThatWentFirstEndsTheirMotionAtOnce() async throws {
        for wentFirst in [true, false] {
            let fixture = try fixture()
            let session = try await armed(fixture)
            fixture.world.motion = .toRest
            follow(strip(scrolledBy: 0), fixture, at: .start)
            if wentFirst { XCTAssertTrue(goFirst(strip(scrolledBy: Self.column), fixture)) }
            try XCTUnwrap(fixture.world.running.first { $0.token == Self.right }).onEnd()
            XCTAssertFalse(session.panel.isRevealed)
            XCTAssertEqual(fixture.world.endedMotions, wentFirst ? [fixture.workspace] : [])
            XCTAssertEqual(follow(strip(scrolledBy: Self.column / 2), fixture), .moveWindows)
            fixture.slides.end(Self.display)
            XCTAssertEqual(fixture.world.endedMotions.count, wentFirst ? 1 : 0)
        }
    }

    func testFingersThatTakeOverASlideKeepTheirMotionWhenThePicturesGo() async throws {
        for losesFeed in [true, false] {
            let fixture = try fixture()
            _ = try await armed(fixture)
            fixture.world.motion = .toRest
            follow(strip(scrolledBy: 0), fixture, at: .start)
            XCTAssertTrue(goFirst(strip(scrolledBy: Self.column), fixture))
            let animations = fixture.controller.workspaceManager.animationDriver
            _ = animations.beginGesture(in: fixture.workspace, isTrackpad: true)
            fixture.world.motion = .fingers
            if losesFeed {
                try XCTUnwrap(fixture.world.running.first { $0.token == Self.right }).onEnd()
            } else {
                let unknown = WindowToken(pid: Self.next.pid, windowId: Self.float.windowId + 1)
                XCTAssertEqual(follow([(unknown, Self.frame(0))], fixture), .moveWindows)
            }
            XCTAssertTrue(fixture.world.endedMotions.isEmpty)
            XCTAssertTrue(animations.hasGesture(in: fixture.workspace))
            XCTAssertEqual(follow(strip(scrolledBy: 0), fixture), .moveWindows)
        }
    }

    func testWindowsInPlaceStayThereWhenAPlanCannotBeDrawn() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        fixture.world.motion = .toRest
        follow(strip(scrolledBy: 0), fixture, at: .start)
        XCTAssertTrue(goFirst(strip(scrolledBy: Self.column), fixture))
        let wider = Self.frame(0).insetBy(dx: -NiriSlideStrip.sizeTolerance * 2, dy: 0)
        XCTAssertEqual(follow([(Self.left, wider), (Self.right, Self.frame(1))], fixture), .movePictures)
        XCTAssertFalse(session.panel.isRevealed)
        XCTAssertEqual(fixture.world.endedMotions, [fixture.workspace])
    }

    func testTurningThePicturesOffMidSlideEndsTheMotion() async throws {
        let fixture = try fixture()
        _ = try await armed(fixture)
        fixture.world.motion = .toRest
        follow(strip(scrolledBy: 0), fixture, at: .start)
        XCTAssertTrue(goFirst(strip(scrolledBy: Self.column), fixture))
        fixture.slides.stop()
        XCTAssertEqual(fixture.world.endedMotions, [fixture.workspace])
    }

    func testALandedSlideLeavesTheNextMotionAlone() async throws {
        let fixture = try fixture()
        _ = try await armed(fixture)
        fixture.world.motion = .toRest
        follow(strip(scrolledBy: 0), fixture, at: .start)
        XCTAssertTrue(goFirst(strip(scrolledBy: Self.column), fixture))
        fixture.slides.motionEnded(on: Self.display)
        fixture.slides.end(Self.display)
        XCTAssertTrue(fixture.world.endedMotions.isEmpty)
    }

    func testWindowsLeftBehindByStillFingersCatchUpOnceUncovered() async throws {
        let fixture = try fixture()
        _ = try await armed(fixture)
        let animations = fixture.controller.workspaceManager.animationDriver
        _ = animations.beginGesture(in: fixture.workspace, isTrackpad: true)
        fixture.world.motion = .fingers
        follow(strip(scrolledBy: 0), fixture)
        try XCTUnwrap(fixture.world.running.first { $0.token == Self.right }).onEnd()
        var trackpad: AnimationDriver.TrackpadLayout?
        _ = animations.tickResult(in: fixture.workspace, at: CACurrentMediaTime(), trackpad: &trackpad)
        XCTAssertEqual(trackpad?.needsLayout, true)
    }

    func testClicksGoToTheWindowsThePicturesShow() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        let pictured = fixture.controller.mouseEventHandler.inputTapThread.picturedWindows
        XCTAssertEqual(pictured.shown, .init())
        let panel = UInt32(session.panel.windowNumber)
        for offset in [0, Self.column / 3] {
            let planned = strip(scrolledBy: offset)
            follow(planned, fixture)
            XCTAssertEqual(pictured.shown.panels, [
                .init(id: panel, area: ScreenCoordinateSpace.toWindowServer(rect: Self.area))
            ])
            XCTAssertEqual(
                pictured.shown.places.sorted { $0.windowId < $1.windowId },
                planned.map {
                    .init(
                        windowId: UInt32($0.0.windowId), frame: ScreenCoordinateSpace.toWindowServer(rect: $0.1),
                        height: 0, panel: panel
                    )
                }
            )
        }
        follow(strip(scrolledBy: 0), fixture)
        fixture.slides.windowRemoved(Self.left)
        XCTAssertEqual(pictured.shown, .init())
    }

    func testLiftingTheFingersKeepsThePicturesForTheSnapThatFollows() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        fixture.controller.workspaceManager.withNiriViewportState(for: fixture.workspace) { state in
            state.animateToOffset(Self.column, motion: .enabled)
        }
        XCTAssertTrue(fixture.controller.workspaceManager.animationDriver.hasMotion(in: fixture.workspace))
        fixture.slides.fingersLifted()
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
    }

    func testASlideOnAnotherDisplayLeavesThisOneAlone() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        let other = secondDisplay()
        _ = fixture.slides.follow(plan(strip(scrolledBy: 0), in: fixture.workspace, monitor: other))
        XCTAssertFalse(session.panel.isRevealed)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertNil(fixture.slides.sessions[other.displayId])
    }

    func testAHeldShortcutPreparesTheDisplayItMovesOnTo() throws {
        let fixture = try fixture()
        let focus = try XCTUnwrap(HotkeyBindingRegistry.defaults().first { $0.command == .focus(.left) })
        fixture.slides.setShortcuts([
            HotkeyBinding(
                id: focus.id,
                command: focus.command,
                binding: .init(keyCode: 123, modifiers: UInt32(optionKey))
            )
        ])
        fixture.slides.modifiersChanged(.option)
        let other = secondDisplay()
        fixture.world.scene = scene(in: fixture.workspace, monitor: other)
        _ = fixture.slides.follow(plan(strip(scrolledBy: 0), in: fixture.workspace, monitor: other, at: .end))
        XCTAssertNil(fixture.slides.sessions[other.displayId])
        _ = fixture.slides.follow(plan(strip(scrolledBy: 0), in: fixture.workspace, monitor: other))
        XCTAssertEqual(fixture.slides.sessions[other.displayId]?.monitor, other)
    }

    private func secondDisplay() -> Monitor {
        let frame = Self.area.offsetBy(dx: Self.area.width, dy: 0)
        return Monitor(
            id: .init(displayId: Self.display + 1), displayId: Self.display + 1, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Second slide test"
        )
    }

    func testAnIncomingWindowWithoutAPictureShowsRealWindows() async throws {
        let fixture = try fixture()
        fixture.world.uncapturable = [Self.next]
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testVisibleWindowsStartBeforeTheNextColumn() async throws {
        let fixture = try fixture()
        _ = try await armed(fixture)
        XCTAssertEqual(fixture.world.started, [Self.left, Self.right, Self.next])
    }

    func testAWindowKeepsChangingWhileItSlides() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertEqual(picturesOnLayers(session), Array(repeating: ObjectIdentifier(fixture.picture.surface), count: 2))
        let later = try Self.picture()
        fixture.world.deliver(later)
        XCTAssertEqual(picturesOnLayers(session), Array(repeating: ObjectIdentifier(later.surface), count: 2))
    }

    func testAColumnComingIntoViewBringsTheOneBeyondItAndDropsTheOneLeftBehind() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        let beyond = WindowToken(pid: 103, windowId: 204)
        follow(strip(scrolledBy: 0), fixture)
        var ahead = scene(in: fixture.workspace, monitor: fixture.monitor, beyond: [beyond])
        fixture.world.scene = ahead
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertEqual(fixture.world.started.last, beyond)
        fixture.world.deliver(fixture.picture)
        XCTAssertEqual(shownFrames(session), strip(scrolledBy: Self.column / 2).map(\.1))

        ahead = NiriSlideScene(
            workspaceId: ahead.workspaceId, monitor: ahead.monitor, area: ahead.area, scale: ahead.scale,
            tiles: Array(ahead.tiles.dropFirst()), floating: []
        )
        fixture.world.scene = ahead
        follow([Self.right, Self.next, beyond].enumerated().map {
            ($1, Self.frame($0 + 1, scrolledBy: Self.column * 3 / 2))
        }, fixture)
        XCTAssertTrue(session.panel.isRevealed)
        XCTAssertEqual(fixture.world.running.map(\.token), [Self.right, Self.next, beyond])
        XCTAssertTrue(session.strip.awaits(UInt32(Self.left.windowId)))
    }

    func testATabbedColumnComingIntoViewUncoversTheRealOnes() async throws {
        let fixture = try fixture()
        fixture.world.scene = scene(in: fixture.workspace, monitor: fixture.monitor, nextIsTabbed: true)
        let session = try await armed(fixture)
        XCTAssertEqual(fixture.world.started, [Self.left, Self.right])
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
        follow(strip(scrolledBy: Self.column / 2), fixture)
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testAFeedThatEndsUncoversTheRealOnesAndWaitsForTheWindowToChange() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        let ended = try XCTUnwrap(fixture.world.running.first { $0.token == Self.right })
        ended.onEnd()
        XCTAssertFalse(session.panel.isRevealed)
        XCTAssertEqual(session.phase, .native)
        await survey(fixture, session)
        XCTAssertEqual(fixture.world.started, [Self.left, Self.right, Self.next])
        fixture.slides.windowFrameChanged(UInt32(Self.right.windowId))
        await survey(fixture, session)
        XCTAssertEqual(fixture.world.started, [Self.left, Self.right, Self.next, Self.right])
        fixture.world.deliver(fixture.picture)
        ended.onEnd()
        follow(strip(scrolledBy: 0), fixture, at: .end)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
    }

    func testAFeedThatFailsAfterLandingIsNotStartedAgain() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        fixture.slides.motionEnded(on: Self.display)
        fixture.slides.windowRemoved(Self.left)
        XCTAssertEqual(session.phase, .ready)
        let started = fixture.world.started
        try XCTUnwrap(fixture.world.running.first { $0.token == Self.right }).onEnd()
        await survey(fixture, session)
        XCTAssertEqual(fixture.world.started, started)
        XCTAssertTrue(fixture.slides.sessions[Self.display] === session)
    }

    func testAReplacedSessionEndsEverythingWhileItStillAwaitsTheWindowOrder() async throws {
        let fixture = try fixture()
        let old = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertFalse(picturesOnLayers(old).isEmpty)
        let gate = ManualSleeper()
        fixture.world.orderGate = gate
        fixture.slides.survey(Self.display)
        await gate.waitForPendingSleeps(1)
        fixture.slides.end(Self.display)
        XCTAssertTrue(fixture.world.running.isEmpty)
        XCTAssertNil(old.panel.content.sublayers)
        fixture.world.orderGate = nil
        let new = try await armed(fixture)
        gate.resumeNext()
        await old.survey?.value
        XCTAssertFalse(old === new)
        XCTAssertTrue(fixture.slides.sessions[Self.display] === new)
        XCTAssertEqual(fixture.world.running.count, fixture.world.scene?.tiles.count)
    }

    func testSwitchingThePicturesOnTakesTheShortcutsInUse() throws {
        let fixture = try fixture()
        let controller = fixture.controller
        let focus = try XCTUnwrap(HotkeyBindingRegistry.defaults().first { $0.command == .focus(.left) })
        let scripted = UInt32(controlKey | cmdKey)
        controller.hotkeys.updateBindings([
            HotkeyBinding(id: focus.id, command: focus.command, binding: .init(keyCode: 123, modifiers: scripted))
        ])
        controller.hasStartedServices = true
        controller.settings.niri.picturesWhileSliding = true
        controller.syncPicturesWhileSliding()
        XCTAssertEqual(controller.layoutRefreshController.slidePictures?.shortcutModifiers, [scripted])
        controller.settings.niri.picturesWhileSliding = false
        controller.syncPicturesWhileSliding()
        XCTAssertNil(controller.layoutRefreshController.slidePictures)
    }

    func testOnlyShownWindowsHoldAPictureOnTheirLayer() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        XCTAssertTrue(picturesOnLayers(session).isEmpty)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertEqual(picturesOnLayers(session).count, strip(scrolledBy: 0).count)
        fixture.slides.motionEnded(on: Self.display)
        fixture.slides.windowRemoved(Self.left)
        fixture.world.deliver(fixture.picture)
        XCTAssertTrue(picturesOnLayers(session).isEmpty)
    }

    func testANeighborThatDoesNotFitTheLimitLeavesTheVisibleOnesAlone() async throws {
        let small = NiriSlideFeed.estimatedBytes(ofWindow: Self.tile, scale: 1)
        let fittingWindows = 2.5
        let scale = (Double(PreviewCaptureCoordinator.workspaceSwipeBudget) / fittingWindows / Double(small))
            .squareRoot()
        let fixture = try fixture(scale: CGFloat(scale))
        fixture.slides.fingersArmed(on: Self.display)
        let session = try XCTUnwrap(fixture.slides.sessions[Self.display])
        await session.survey?.value
        await survey(fixture, session)
        XCTAssertEqual(fixture.world.started, [Self.left, Self.right])
        XCTAssertEqual(fixture.world.running.map(\.token), [Self.left, Self.right])
    }

    func testEverythingEndsOnceTheFingersLift() async throws {
        let previews = PreviewCaptureCoordinator.shared
        let reserved = previews.budgetUsage.reservedBytes
        let fixture = try fixture()
        weak var ended: NiriSlideSession?
        var late: (@MainActor (OverviewPreviewFrame) -> Void)?
        do {
            ended = try await armed(fixture)
            late = fixture.world.running.first?.onFrame
        }
        XCTAssertGreaterThan(previews.budgetUsage.reservedBytes, reserved)
        fixture.slides.fingersLifted()
        XCTAssertNil(ended)
        XCTAssertTrue(fixture.world.running.isEmpty)
        XCTAssertEqual(previews.budgetUsage.reservedBytes, reserved)
        try XCTUnwrap(late)(fixture.picture)
        XCTAssertTrue(fixture.slides.sessions.isEmpty)
    }

    func testAFloatingWindowThatChangesItsSizeUncoversTheRealOnes() async throws {
        let fixture = try fixture(floating: [Self.float])
        let tiles = try XCTUnwrap(fixture.world.order)
        fixture.world.order = [onScreen(Self.float, Self.frame(0))] + tiles
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
        let wider = Self.frame(0).insetBy(dx: -NiriSlideStrip.sizeTolerance * 2, dy: 0)
        fixture.world.order = [onScreen(Self.float, wider)] + tiles
        await survey(fixture, session)
        XCTAssertFalse(session.panel.isRevealed)
        XCTAssertEqual(fixture.world.started.last, Self.float)
    }

    func testAFloatingWindowThatVanishesUncoversTheRealOnes() async throws {
        let fixture = try fixture(floating: [Self.float])
        let tiles = fixture.world.order
        fixture.world.order?.insert(onScreen(Self.float, Self.frame(0)), at: 0)
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertTrue(session.panel.isRevealed)
        fixture.world.order = tiles
        await survey(fixture, session)
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testAnUnknownWindowOrderUncoversTheRealOnes() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        fixture.world.order = nil
        await survey(fixture, session)
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testAWindowClosedDuringTheFadeEndsItAtOnce() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        let final = strip(scrolledBy: Self.column)
        place(final + [(Self.left, Self.frame(0, scrolledBy: Self.column))], in: fixture.world)
        follow(final, fixture, at: .end)
        await session.readback?.value
        let layer = try XCTUnwrap(session.panel.contentView?.layer)
        XCTAssertEqual(layer.animationKeys()?.count, 1)
        fixture.slides.windowRemoved(Self.left)
        XCTAssertNil(layer.animationKeys())
    }

    func testDisabledHotkeysPrepareNothing() throws {
        let fixture = try fixture()
        let focus = try XCTUnwrap(HotkeyBindingRegistry.defaults().first { $0.command == .focus(.left) })
        fixture.slides.setShortcuts([
            HotkeyBinding(
                id: focus.id,
                command: focus.command,
                binding: .init(keyCode: 123, modifiers: UInt32(optionKey))
            )
        ])
        fixture.controller.hotkeysEnabled = false
        fixture.slides.modifiersChanged(.option)
        XCTAssertTrue(fixture.slides.sessions.isEmpty)
    }

    func testOnlyShortcutsThatMoveColumnsPrepareAnything() throws {
        let fixture = try fixture()
        let defaults = HotkeyBindingRegistry.defaults()
        let focus = try XCTUnwrap(defaults.first { $0.command == .focus(.left) })
        let palette = try XCTUnwrap(defaults.first { $0.command == .openCommandPalette })
        let bindings = [
            HotkeyBinding(
                id: focus.id,
                command: focus.command,
                binding: .init(keyCode: 123, modifiers: UInt32(optionKey))
            ),
            HotkeyBinding(
                id: palette.id, command: palette.command, binding: .init(keyCode: 49, modifiers: UInt32(controlKey))
            )
        ]
        fixture.controller.workspaceManager.applyMonitorConfigurationChange([fixture.monitor])
        fixture.slides.setShortcuts(bindings)
        fixture.slides.modifiersChanged(.control)
        XCTAssertTrue(fixture.slides.sessions.isEmpty)
        fixture.slides.modifiersChanged(.option)
        XCTAssertNotNil(fixture.slides.sessions[Self.display])
        fixture.slides.modifiersChanged([])
        XCTAssertTrue(fixture.slides.sessions.isEmpty)

        fixture.slides.modifiersChanged(.option)
        fixture.world.modifiers = .option
        fixture.slides.survey(Self.display)
        XCTAssertNotNil(fixture.slides.sessions[Self.display])
        fixture.world.modifiers = []
        fixture.slides.survey(Self.display)
        XCTAssertTrue(fixture.slides.sessions.isEmpty)
    }

    func testAWindowThatAppearsMidSlideUncoversTheRealOnes() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        fixture.world.order?.insert(onScreen(Self.float, Self.frame(0)), at: 0)
        await survey(fixture, session)
        XCTAssertFalse(session.panel.isRevealed)
    }

    func testAClosedWindowDoesNotBringPicturesBackMidSlide() async throws {
        let fixture = try fixture()
        fixture.world.uncapturable = [Self.right]
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        XCTAssertEqual(session.phase, .native)
        fixture.slides.windowRemoved(Self.left)
        XCTAssertEqual(session.phase, .native)
    }

    func testALayoutDuringTheFadeDoesNotShowThePicturesAgain() async throws {
        let fixture = try fixture()
        let session = try await armed(fixture)
        follow(strip(scrolledBy: 0), fixture)
        let final = strip(scrolledBy: Self.column)
        place(final + [(Self.left, Self.frame(0, scrolledBy: Self.column))], in: fixture.world)
        follow(final, fixture, at: .end)
        await session.readback?.value
        XCTAssertFalse(session.panel.isRevealed)
        follow(final, fixture, at: .end)
        XCTAssertFalse(session.panel.isRevealed)
    }
}
