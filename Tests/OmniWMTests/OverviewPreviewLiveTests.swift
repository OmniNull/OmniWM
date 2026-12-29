// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import IOSurface
@testable import OmniWM
import QuartzCore
import Synchronization
import XCTest

#if OMNIWM_LIVE_CHECKS

    @MainActor
    final class OverviewPreviewLiveTests: XCTestCase {
        private final class Quadrants: NSView {
            var swapped = false
            override var isFlipped: Bool {
                true
            }

            override func draw(_: NSRect) {
                let colors: [NSColor] = swapped ? [.blue, .yellow, .red, .green] : [.red, .green, .blue, .yellow]
                for (index, color) in colors.enumerated() {
                    color.setFill()
                    NSRect(
                        x: CGFloat(index % 2) * bounds.width / 2,
                        y: CGFloat(index / 2) * bounds.height / 2,
                        width: bounds.width / 2,
                        height: bounds.height / 2
                    ).fill()
                }
            }
        }

        @MainActor
        private final class LiveFrames {
            private let output: OverviewPreviewStream
            private let control: OverviewNativePreviewStream
            private let ready: AsyncStream<Void>

            init(of window: NSWindow, pixels: Int) {
                let (ready, continuation) = AsyncStream.makeStream(of: Void.self)
                self.ready = ready
                output = OverviewPreviewStream(
                    onReady: { continuation.yield() }, onFailure: { continuation.finish() }
                )
                control = OverviewNativePreviewStream(
                    token: WindowToken(pid: getpid(), windowId: window.windowNumber),
                    pixelWidth: pixels, pixelHeight: pixels, output: output
                )
            }

            func start() async throws {
                try await control.start()
            }

            func stop() {
                output.invalidate()
                control.stop()
            }

            func next(where matches: @MainActor (OverviewPreviewFrame) -> Bool) async -> OverviewPreviewFrame? {
                for await _ in ready {
                    if let frame = output.take(), matches(frame) { return frame }
                }
                return nil
            }
        }

        private static let pixels = 200

        private func makePanel(_ size: CGSize) throws -> (panel: NSPanel, quadrants: Quadrants) {
            guard CGPreflightScreenCaptureAccess() else {
                throw MissingTestPrerequisite("Screen Recording permission is required")
            }
            _ = NSApplication.shared
            let screen = try XCTUnwrap(NSScreen.main)
            let panel = NSPanel(
                contentRect: CGRect(
                    x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                    width: size.width, height: size.height
                ),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            let quadrants = Quadrants(frame: CGRect(origin: .zero, size: size))
            panel.contentView = quadrants
            panel.orderBack(nil)
            redraw(panel, quadrants)
            return (panel, quadrants)
        }

        private func redraw(_ panel: NSPanel, _ quadrants: Quadrants) {
            quadrants.needsDisplay = true
            panel.displayIfNeeded()
            CATransaction.flush()
        }

        private func nextFrame(
            from frames: LiveFrames, where matches: @escaping @MainActor (OverviewPreviewFrame) -> Bool = { _ in true }
        ) async throws -> OverviewPreviewFrame {
            let searched = expectation(description: "search for a matching native preview ended")
            let search = Task {
                let frame = await frames.next(where: matches)
                searched.fulfill()
                return frame
            }
            await fulfillment(of: [searched], timeout: failureBound)
            search.cancel()
            let frame = await search.value
            return try XCTUnwrap(frame)
        }

        private func firstFrame(
            of window: NSWindow, where matches: @escaping @MainActor (OverviewPreviewFrame) -> Bool = { _ in true }
        ) async throws -> OverviewPreviewFrame {
            let frames = LiveFrames(of: window, pixels: Self.pixels)
            defer { frames.stop() }
            try await frames.start()
            return try await nextFrame(from: frames, where: matches)
        }

        private func quadrantColors(_ frame: OverviewPreviewFrame) -> [SampleColor] {
            [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)].map { dominantColor(frame, x: $0, y: $1) }
        }

        private func showsQuadrants(_ frame: OverviewPreviewFrame, swapped: Bool) -> Bool {
            quadrantColors(frame) == (swapped ? [.blue, .yellow, .red, .green] : [.red, .green, .blue, .yellow])
        }

        private func assertQuadrants(_ frame: OverviewPreviewFrame, swapped: Bool = false, line: UInt = #line) {
            XCTAssertTrue(showsQuadrants(frame, swapped: swapped), "\(quadrantColors(frame))", line: line)
        }

        private func windowPixels(in frame: OverviewPreviewFrame) -> CGSize {
            CGSize(
                width: frame.contentsRect.width * CGFloat(frame.surface.width),
                height: frame.contentsRect.height * CGFloat(frame.surface.height)
            )
        }

        private func assertShape(_ frame: OverviewPreviewFrame, of size: CGSize, line: UInt = #line) {
            let pixels = windowPixels(in: frame)
            XCTAssertGreaterThan(frame.contentsRect.minX, 0, "the picture carries the shadow", line: line)
            XCTAssertGreaterThan(frame.contentsRect.minY, 0, "the picture carries the shadow", line: line)
            XCTAssertLessThan(frame.contentsRect.maxX, 1, line: line)
            XCTAssertLessThan(frame.contentsRect.maxY, 1, line: line)
            XCTAssertEqual(pixels.width / size.width, pixels.height / size.height, accuracy: 1e-6, line: line)
        }

        private func shows(_ size: CGSize, _ frame: OverviewPreviewFrame) -> Bool {
            let pixels = windowPixels(in: frame)
            return (pixels.width > pixels.height) == (size.width > size.height)
        }

        func testNativeStreamFollowsItsWindowsShapeAndPreservesRetainedFrame() async throws {
            let wide = CGSize(width: 320, height: 160)
            let tall = CGSize(width: wide.height, height: wide.width)
            let (panel, quadrants) = try makePanel(wide)
            defer { panel.close() }
            let frames = LiveFrames(of: panel, pixels: Self.pixels)
            defer { frames.stop() }
            try await frames.start()
            let first = try await nextFrame(from: frames)
            assertShape(first, of: wide)
            assertQuadrants(first)

            panel.setContentSize(tall)
            for _ in 1 ... 5 {
                quadrants.swapped.toggle()
                redraw(panel, quadrants)
                let swapped = quadrants.swapped
                let latest = try await nextFrame(from: frames) { [self] in
                    shows(tall, $0) && showsQuadrants($0, swapped: swapped)
                }
                assertShape(latest, of: tall)
                assertQuadrants(latest, swapped: swapped)
                assertQuadrants(first)
            }
            XCTAssertFalse(panel.isKeyWindow)
        }

        private nonisolated static let createStream = Mutex<SkyLightSurfaceFunctions.CreateWindowStreamFunc?>(nil)
        private nonisolated static let onStatus = Mutex<(@Sendable (Int32) -> Void)?>(nil)

        func testHiddenWindowReportsItselfAndResumesOnTheSameStream() async throws {
            let (panel, quadrants) = try makePanel(CGSize(width: 320, height: 320))
            defer { panel.close() }
            let sky = SkyLight.shared
            let (statuses, report) = AsyncStream.makeStream(of: Int32.self)
            let (ready, signal) = AsyncStream.makeStream(of: Void.self)
            let output = OverviewPreviewStream(onReady: { signal.yield() }, onFailure: { signal.finish() })
            Self.createStream.withLock { $0 = sky.surfaces.createWindowStream }
            Self.onStatus.withLock { $0 = { report.yield($0) } }
            defer { Self.onStatus.withLock { $0 = nil } }
            var functions = try XCTUnwrap(sky.windowStreamFunctions)
            functions.create = { windowId, options, properties, queue, handler in
                let create = OverviewPreviewLiveTests.createStream.withLock { $0 }
                return create?(windowId, options, properties, queue) { status, time, surface, update in
                    OverviewPreviewLiveTests.onStatus.withLock { $0 }?(status)
                    handler(status, time, surface, update)
                }
            }
            let stream = SkyLightWindowStream(
                token: WindowToken(pid: getpid(), windowId: panel.windowNumber),
                size: .fitting(CGSize(width: Self.pixels, height: Self.pixels)), pace: .preview,
                functions: functions,
                connection: try XCTUnwrap(sky.captureConnection()),
                onFrame: { surface, size, rect in
                    if let frame = OverviewPreviewFrame(surface: surface, windowSize: size, windowRect: rect) {
                        output.offer(frame)
                    }
                },
                onStop: { output.sourceStopped() }
            )
            try await stream.start()
            let hidden = expectation(description: "the stream reports that nothing is shown")
            let watch = Task {
                for await status in statuses where status != CGDisplayStreamFrameStatus.frameComplete.rawValue
                    && status != CGDisplayStreamFrameStatus.frameIdle.rawValue
                {
                    XCTAssertNotEqual(status, CGDisplayStreamFrameStatus.stopped.rawValue)
                    hidden.fulfill()
                    return
                }
            }
            let shown = expectation(description: "the window is shown first")
            let firstPicture = Task {
                for await _ in ready where output.take() != nil { break }
                shown.fulfill()
            }
            await fulfillment(of: [shown], timeout: failureBound)
            firstPicture.cancel()
            panel.orderOut(nil)
            CATransaction.flush()
            await fulfillment(of: [hidden], timeout: failureBound)
            watch.cancel()

            quadrants.swapped = true
            panel.orderBack(nil)
            redraw(panel, quadrants)
            let resumed = expectation(description: "the same stream shows the window again")
            let search = Task {
                for await _ in ready {
                    if let frame = output.take(), showsQuadrants(frame, swapped: true) {
                        resumed.fulfill()
                        return
                    }
                }
            }
            await fulfillment(of: [resumed], timeout: failureBound)
            search.cancel()
            output.invalidate()
            await stream.stop()
        }

        func testWindowNumberOfAnotherProcessIsRefused() async throws {
            let (panel, _) = try makePanel(CGSize(width: 320, height: 320))
            defer { panel.close() }
            let stream = try XCTUnwrap(SkyLight.shared.windowStream(
                for: WindowToken(pid: getpid() + 1, windowId: panel.windowNumber),
                size: .fitting(CGSize(width: Self.pixels, height: Self.pixels)), pace: .preview,
                onFrame: { _, _, _ in }, onStop: {}
            ))
            do {
                try await stream.start()
                XCTFail("The window belongs to this process, not to the one the token names")
            } catch {
                XCTAssertEqual(error as? SkyLightWindowStream.StartFailure, .windowUnavailable)
            }
        }

        func testCaptureOpensReopensAndSkipsExcludedWindows() async throws {
            let (panel, _) = try makePanel(CGSize(width: 320, height: 320))
            defer { panel.close() }
            let (excluded, _) = try makePanel(CGSize(width: 320, height: 320))
            defer { excluded.close() }
            let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
            registry.register(excluded, surfaceId: "excluded", policy: SurfacePolicy(
                kind: .utility, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            ))
            defer { registry.unregister(excluded) }
            let capture = OverviewThumbnailCapture(
                coordinator: PreviewCaptureCoordinator(ownedWindowRegistry: registry)
            )
            defer { capture.clear() }
            let shown = WindowHandle(id: WindowToken(pid: getpid(), windowId: panel.windowNumber))
            let hidden = WindowHandle(id: WindowToken(pid: getpid(), windowId: excluded.windowNumber))
            let requests = [hidden, shown].map {
                OverviewPreviewRequest(handle: $0, pixelWidth: Self.pixels, pixelHeight: Self.pixels)
            }
            for round in 1 ... 2 {
                let arrived = expectation(description: "a live picture after open \(round)")
                arrived.assertForOverFulfill = false
                let settled = expectation(description: "no picture is still expected after open \(round)")
                settled.assertForOverFulfill = false
                capture.onPreview = { handle, frame in
                    XCTAssertTrue(handle === shown)
                    if frame != nil { arrived.fulfill() }
                }
                capture.onReadinessChange = { [weak capture] in
                    if capture?.hasPendingFirstFrames == false { settled.fulfill() }
                }
                capture.reconcile(represented: [shown, hidden], visible: requests)
                await fulfillment(of: [arrived, settled], timeout: failureBound)
                assertQuadrants(try XCTUnwrap(capture.preview(for: shown)))
                XCTAssertNil(capture.preview(for: hidden))
                capture.clear()
            }
        }

        func testReopenedPreviewAfterWindowDoublesInWidth() async throws {
            let square = CGSize(width: 320, height: 320)
            let doubled = CGSize(width: square.width * 2, height: square.height)
            let (panel, quadrants) = try makePanel(square)
            defer { panel.close() }
            let handle = WindowHandle(id: WindowToken(pid: getpid(), windowId: panel.windowNumber))

            let watching = LiveFrames(of: panel, pixels: Self.pixels)
            defer { watching.stop() }
            try await watching.start()
            let original = try await nextFrame(from: watching)
            assertShape(original, of: square)
            var reopened: [OverviewPreviewFrame] = []
            for size in [doubled, square] {
                panel.setContentSize(size)
                redraw(panel, quadrants)
                _ = try await nextFrame(from: watching) { [self] in
                    shows(size, $0) && showsQuadrants($0, swapped: false)
                }
                let first = try await firstFrame(of: panel)
                assertShape(first, of: size)
                assertQuadrants(first)
                reopened.append(first)
            }

            let item = WindowSwitcherItem(
                handle: handle, title: "Resize", appName: "Test", icon: nil,
                workspaceName: "1", isMinimized: false
            )
            let tile = WindowSwitcherTile(
                item: item, size: CGSize(width: 220, height: 207), selected: false,
                content: .init(items: [item], selected: nil, scope: .activeWorkspace, hasCaptureAccess: true)
            )
            let tilePanel = NSPanel(
                contentRect: CGRect(origin: CGPoint(x: 800, y: 100), size: tile.bounds.size),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            tilePanel.isReleasedWhenClosed = false
            tilePanel.ignoresMouseEvents = true
            tilePanel.contentView = tile
            tilePanel.orderBack(nil)
            defer { tilePanel.close() }
            for frame in [original] + reopened {
                tile.updatePreview(frame)
                tilePanel.displayIfNeeded()
                CATransaction.flush()
                _ = try await firstFrame(of: tilePanel) { [self] in showsQuadrants($0, swapped: false) }
            }
        }

        private enum SampleColor {
            case red, green, blue, yellow, unknown
        }

        private func dominantColor(_ frame: OverviewPreviewFrame, x: CGFloat, y: CGFloat) -> SampleColor {
            let surface = frame.surface
            XCTAssertEqual(surface.lock(options: .readOnly, seed: nil), 0)
            defer { _ = surface.unlock(options: .readOnly, seed: nil) }
            let rect = frame.contentsRect
            let column = Int((rect.minX + rect.width * x) * CGFloat(surface.width))
            let row = Int((rect.minY + rect.height * y) * CGFloat(surface.height))
            let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
            let offset = row * surface.bytesPerRow + column * 4
            let blue = bytes[offset]
            let green = bytes[offset + 1]
            let red = bytes[offset + 2]
            if red > 180, green < 80, blue < 80 { return .red }
            if green > 180, red < 80, blue < 80 { return .green }
            if blue > 180, red < 80, green < 80 { return .blue }
            if red > 180, green > 180, blue < 80 { return .yellow }
            return .unknown
        }
    }
#endif
