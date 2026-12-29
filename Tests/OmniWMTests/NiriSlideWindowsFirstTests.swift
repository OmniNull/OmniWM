// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import IOSurface
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class NiriSlideWindowsFirstTests: XCTestCase {
    private static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private static let pid: pid_t = 963_001
    private static let windowIds = 963_101 ... 963_104
    private static let tick: TimeInterval = 1 / 60

    @MainActor
    private final class Feeds {
        var waiting: [@MainActor () -> Void] = []
        var ends: [@MainActor () -> Void] = []

        func deliver() {
            waiting.forEach { $0() }
            waiting.removeAll()
        }
    }

    @MainActor private struct Fixture {
        let controller: WMController
        let engine: NiriLayoutEngine
        let monitor: Monitor
        let workspace: WorkspaceDescriptor.ID
        let feeds: Feeds
        let session: NiriSlideSession
        let pid = NiriSlideWindowsFirstTests.pid

        var refresh: LayoutRefreshController {
            controller.layoutRefreshController
        }

        var isSliding: Bool {
            refresh.niriHandler.scrollAnimationByDisplay[monitor.displayId] == workspace
        }

        var drawnInView: [CGRect] {
            inView(engine.captureWindowFrames(in: workspace).values)
        }

        var pictured: [CGRect] {
            inView((session.panel.content.sublayers ?? []).lazy.filter { !$0.isHidden }.map {
                CGRect(origin: $0.position, size: $0.bounds.size)
                    .offsetBy(dx: session.strip.area.minX, dy: session.strip.area.minY)
            })
        }

        private func inView(_ frames: some Sequence<CGRect>) -> [CGRect] {
            frames.filter {
                let part = $0.intersection(session.strip.area)
                return min(part.width, part.height) > NiriSlideStrip.parkedReveal
            }.sorted { $0.minX < $1.minX }
        }

        var writes: [WindowToken: Set<Substring>] {
            var writes: [WindowToken: Set<Substring>] = [:]
            for line in FrameApplyTrace.shared.dump().split(separator: "\n") {
                guard let match = line.firstMatch(of: #/request=(\d+) win=(\d+) .*target=(\(.*?\))/#),
                      let windowId = Int(match.output.2)
                else { continue }
                writes[WindowToken(pid: pid, windowId: windowId), default: []]
                    .insert(match.output.1 + " " + match.output.3)
            }
            return writes
        }

        func focusNextColumn() async {
            XCTAssertTrue(controller.niriLayoutHandler.focusAdjacentColumn(step: 1, in: workspace, on: monitor))
            await completeRefreshes()
        }

        func moveColumn() async {
            XCTAssertEqual(controller.commandHandler.performCommand(.moveColumn(.left)), .executed)
            await completeRefreshes()
        }

        func tick(at time: TimeInterval) {
            feeds.deliver()
            refresh.niriHandler.tickScrollAnimation(targetTime: time, displayId: monitor.displayId)
        }

        private func completeRefreshes() async {
            while let task = refresh.layoutState.activeRefreshTask { await task.value }
        }
    }

    func testEachWindowMovesOnceWhileItsPictureSlides() async throws {
        for slide in [Fixture.focusNextColumn, Fixture.moveColumn] {
            try await assertEachWindowMovesOnce(during: slide)
        }
    }

    private func assertEachWindowMovesOnce(during slide: (Fixture) -> () async -> Void) async throws {
        let fixture = try await makeFixture()
        let (start, placed) = try await start(slide, in: fixture)
        var offsets: Set<CGFloat> = []
        var time = start
        while fixture.isSliding {
            time += Self.tick
            fixture.tick(at: time)
            XCTAssertEqual(fixture.pictured, fixture.drawnInView)
            offsets.formUnion(fixture.pictured.prefix(1).map(\.minX))
        }
        XCTAssertGreaterThan(offsets.count, fixture.drawnInView.count)
        XCTAssertEqual(fixture.writes, placed)
        assertInPlace(fixture)
    }

    private func assertInPlace(_ fixture: Fixture) {
        let settled = fixture.engine.captureWindowFrames(in: fixture.workspace)
        for (token, writes) in fixture.writes {
            let targets = Set(writes.map { $0.drop { $0 != "(" } })
            XCTAssertEqual(targets.count, 1)
            guard let frame = settled[token], fixture.drawnInView.contains(frame) else { continue }
            XCTAssertEqual(targets, [TraceFormat.rect(frame)[...]])
        }
    }

    func testWindowsFollowWhenClicksCannotReachThePictures() async throws {
        let fixture = try await makeFixture()
        fixture.controller.mouseEventHandler.state.eventTap = nil
        XCTAssertEqual(fixture.controller.slideMotion(in: fixture.workspace), .live)
        let (start, placed) = try await start(Fixture.focusNextColumn, in: fixture)
        fixture.tick(at: start + Self.tick * 2)
        XCTAssertTrue(fixture.isSliding)
        XCTAssertNotEqual(fixture.writes, placed)
    }

    func testUncoveringTheWindowsMidSlideLeavesThemWhereTheyAre() async throws {
        let fixture = try await makeFixture()
        let (start, placed) = try await start(Fixture.focusNextColumn, in: fixture)
        fixture.tick(at: start + Self.tick)
        XCTAssertTrue(fixture.isSliding)
        let shown = try XCTUnwrap(fixture.feeds.ends.first)
        shown()
        XCTAssertFalse(fixture.session.panel.isRevealed)
        fixture.tick(at: start + Self.tick * 2)
        XCTAssertFalse(fixture.isSliding)
        XCTAssertEqual(fixture.writes, placed)
        assertInPlace(fixture)
    }

    private func start(
        _ slide: (Fixture) -> () async -> Void, in fixture: Fixture
    ) async throws -> (start: TimeInterval, placed: [WindowToken: Set<Substring>]) {
        await fixture.focusNextColumn()
        XCTAssertFalse(fixture.isSliding)
        FrameApplyTrace.shared.beginCapture()
        addTeardownBlock { FrameApplyTrace.shared.endCapture() }
        let start = CACurrentMediaTime()
        await slide(fixture)()
        XCTAssertTrue(fixture.isSliding)
        XCTAssertTrue(fixture.session.panel.isRevealed)
        XCTAssertEqual(fixture.pictured, fixture.drawnInView)
        let rest = try XCTUnwrap(fixture.refresh.niriHandler.restingLayoutPlan(for: fixture.workspace))
        for change in rest.diff.frameChanges {
            fixture.controller.axManager.confirmFrameWrite(for: change.token.windowId, frame: change.frame)
        }
        let placed = fixture.writes
        XCTAssertFalse(placed.isEmpty)
        return (start, placed)
    }
}

private extension NiriSlideWindowsFirstTests {
    private func makeFixture() async throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "NiriSlideWindowsFirstTests")
        let directory = controller.settings.settingsFileURL.deletingLastPathComponent().deletingLastPathComponent()
        addTeardownBlock { @MainActor in
            controller.hasStartedServices = false
            controller.hotkeys.stop()
            controller.mouseEventHandler.state.eventTap = nil
            controller.mouseEventHandler.cleanup()
            controller.layoutRefreshController.resetState()
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        controller.setAnimationsEnabled(true)
        let monitor = Monitor(
            id: .init(displayId: 93), displayId: 93, frame: Self.screen, visibleFrame: Self.screen,
            hasNotch: false, name: "Main"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        controller.layoutRefreshController.resetState()
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        let engine = try XCTUnwrap(controller.niriEngine)
        for windowId in Self.windowIds {
            let token = controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(Self.pid), windowId: windowId),
                pid: Self.pid, windowId: windowId, to: workspace
            )
            _ = engine.addWindow(token: token, to: workspace, afterSelection: nil)
        }
        controller.layoutRefreshController.renderInteractiveResize(for: workspace)
        for (token, frame) in engine.captureWindowFrames(in: workspace) {
            controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
        }
        controller.hasStartedServices = true
        controller.mouseEventHandler.state.eventTap = CFMachPortCreate(kCFAllocatorDefault, { _, _, _, _ in }, nil, nil)
        let feeds = Feeds()
        let slides = try presentation(of: controller, feeds: feeds)
        controller.layoutRefreshController.slidePictures = slides
        addTeardownBlock { @MainActor in slides.endAll() }
        slides.fingersArmed(on: monitor.displayId)
        let session = try XCTUnwrap(slides.sessions[monitor.displayId])
        await session.survey?.value
        feeds.deliver()
        return Fixture(
            controller: controller, engine: engine, monitor: monitor, workspace: workspace, feeds: feeds,
            session: session
        )
    }

    private func presentation(of controller: WMController, feeds: Feeds) throws -> NiriSlidePresentation {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let wallpaper = try XCTUnwrap(context.makeImage())
        var backend = NiriSlidePresentation.Backend.live
        backend.orderIn = { _ in }
        backend.canCapture = { true }
        backend.windowOrder = { _ in
            Self.windowIds.map { .init(id: UInt32($0), pid: Self.pid, level: 0, bounds: .zero, frame: .zero) }
        }
        backend.wallpaper = { _ in wallpaper }
        backend.feed = { _, size, scale, onFrame, onEnd in
            guard let picture = Self.picture(of: size, scale: scale) else { return nil }
            feeds.waiting.append { onFrame(picture) }
            feeds.ends.append(onEnd)
            return picture
        }
        backend.windowInfo = { _ in nil }
        return NiriSlidePresentation(controller: controller, backend: backend)
    }

    private static func picture(of size: CGSize, scale: CGFloat) -> OverviewPreviewFrame? {
        let pixels = NiriSlideStrip.pixelSize(of: size, scale: scale)
        return IOSurface(properties: [
            .width: Int(pixels.width), .height: Int(pixels.height), .bytesPerElement: MemoryLayout<UInt32>.size,
            .pixelFormat: kCVPixelFormatType_32BGRA
        ]).flatMap {
            OverviewPreviewFrame(surface: $0, windowSize: size, windowRect: CGRect(origin: .zero, size: pixels))
        }
    }
}
