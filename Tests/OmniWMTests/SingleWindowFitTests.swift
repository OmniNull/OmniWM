// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class SingleWindowFitTests: XCTestCase {
    func testDefaultIsFullScreen() {
        XCTAssertEqual(SingleWindowFit().mode, .fill)
        XCTAssertEqual(SingleWindowFit.fullScreen.mode, .fill)
    }

    func testSerializedRoundTrips() {
        XCTAssertEqual(SingleWindowFit(mode: .fill).serialized, "fill")
        XCTAssertEqual(SingleWindowFit(mode: .containerPrimarySpan).serialized, "container_primary_span")
        XCTAssertEqual(SingleWindowFit(mode: .custom, width: 1920, height: 1080).serialized, "1920x1080")
        XCTAssertEqual(SingleWindowFit(mode: .custom, width: 1600, height: 900).serialized, "1600x900")
    }

    func testDecodeNewFormats() {
        XCTAssertEqual(SingleWindowFit(serialized: "fill"), SingleWindowFit(mode: .fill))
        XCTAssertEqual(
            SingleWindowFit(serialized: "container_primary_span"),
            SingleWindowFit(mode: .containerPrimarySpan)
        )
        XCTAssertEqual(
            SingleWindowFit(serialized: "1920x1080"),
            SingleWindowFit(mode: .custom, width: 1920, height: 1080)
        )
        XCTAssertEqual(
            SingleWindowFit(serialized: " 1600X900 "),
            SingleWindowFit(mode: .custom, width: 1600, height: 900)
        )
    }

    func testDecodeGarbageIsRejected() {
        for serialized in ["", "wat", "0x0", "-5x100", "ax9", "column_width", "column-width", "columnwidth"] {
            XCTAssertNil(SingleWindowFit(serialized: serialized), serialized)
        }
    }

    func testPercentageIsNiriOnlyAndRequiresWholePercentagesInRange() {
        XCTAssertTrue(SingleWindowFit.niriModes.contains(.percentage))
        XCTAssertEqual(SingleWindowFit.dwindleModes, [.fill, .custom])
        XCTAssertEqual(SingleWindowFit(mode: .percentage).serialized, "75%")
        for token in ["5%", "75%", "100%"] {
            XCTAssertEqual(SingleWindowFit(serialized: token)?.serialized, token)
        }
        for token in ["%", "75", "0%", "4%", "-5%", "101%", "75.5%", "75%%", "nan%", "1e2%"] {
            XCTAssertNil(SingleWindowFit(serialized: token), token)
        }
    }

    @MainActor
    func testLuauRoundTripsGlobalAndDisplayPercentages() throws {
        var export = SettingsExport.defaults()
        export.niri.singleWindowFit = SingleWindowFit(mode: .percentage, percentage: 75)
        export.monitorNiriSettings = [
            MonitorNiriSettings(
                monitorName: "Portrait",
                singleWindowFit: SingleWindowFit(mode: .percentage, percentage: 65)
            )
        ]

        let data = try SettingsLuauDocument.initialSource(export)
        let source = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(source.contains(#"singleWindowFit = "75%""#))
        XCTAssertTrue(source.contains(#"singleWindowFit = "65%""#))
        let decoded = try SettingsLuauFixture.decode(data)
        XCTAssertEqual(decoded.niri.singleWindowFit, export.niri.singleWindowFit)
        var display = try XCTUnwrap(decoded.monitorNiriSettings.first)
        let settings = NiriSettings()
        settings.apply(decoded.niri, baseline: .defaults())
        XCTAssertEqual(
            settings.resolved(override: display).singleWindowFit,
            export.monitorNiriSettings[0].singleWindowFit
        )
        display.singleWindowFit = nil
        let inherited = settings.resolved(override: display)
        XCTAssertEqual(inherited.singleWindowFit, export.niri.singleWindowFit)
        XCTAssertEqual(inherited.defaultContainerPrimarySpan, 0.5)
    }

    func testLuauRejectsPercentageInDwindle() {
        for (setting, path) in [
            ("dwindle = { singleWindowFit = '75%' }", "dwindle.singleWindowFit"),
            (
                "monitorDwindleOverrides = {{ id = '\(UUID().uuidString)', monitorName = 'Wide', singleWindowFit = '75%' }}",
                "monitorDwindleOverrides[0].singleWindowFit"
            )
        ] {
            XCTAssertThrowsError(try SettingsLuauDocument(Data("return { \(setting) }".utf8))) { error in
                XCTAssertTrue(error.localizedDescription.contains(path), error.localizedDescription)
            }
        }
    }

    func testFrameFillReturnsWorkingFrame() {
        let working = CGRect(x: 100, y: 50, width: 2000, height: 1200)
        XCTAssertEqual(SingleWindowFit(mode: .fill).frame(in: working), working)
        XCTAssertEqual(SingleWindowFit(mode: .containerPrimarySpan).frame(in: working), working)
    }

    func testFrameCustomCentersWhenSmaller() {
        let working = CGRect(x: 100, y: 50, width: 2000, height: 1200)
        let frame = SingleWindowFit(mode: .custom, width: 1920, height: 1080).frame(in: working)
        XCTAssertEqual(frame, CGRect(x: 140, y: 110, width: 1920, height: 1080))
    }

    func testFrameCustomClampsWhenLarger() {
        let working = CGRect(x: 100, y: 50, width: 2000, height: 1200)
        let frame = SingleWindowFit(mode: .custom, width: 3000, height: 1500).frame(in: working)
        XCTAssertEqual(frame, working)
    }

    func testFrameCustomInvalidSizeFallsBackToWorkingFrame() {
        let working = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertEqual(SingleWindowFit(mode: .custom, width: 0, height: 1080).frame(in: working), working)
        XCTAssertEqual(SingleWindowFit(mode: .custom, width: 1920, height: -1).frame(in: working), working)
    }

    func testSettingsLuauRoundTripsSingleWindowFitKeys() throws {
        var export = SettingsExport.defaults()
        export.niri.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
        export.dwindle.singleWindowFit = SingleWindowFit(mode: .custom, width: 1280, height: 720)
        export.monitorNiriSettings = [
            MonitorNiriSettings(
                monitorName: "Portrait",
                singleWindowFit: SingleWindowFit(mode: .containerPrimarySpan)
            )
        ]
        export.monitorDwindleSettings = [
            MonitorDwindleSettings(
                monitorName: "Landscape",
                singleWindowFit: SingleWindowFit(mode: .custom, width: 1024, height: 768)
            )
        ]

        let data = try SettingsLuauDocument.initialSource(export)
        let source = String(decoding: data, as: UTF8.self)
        let decoded = try SettingsLuauFixture.decode(data)

        XCTAssertTrue(source.contains("singleWindowFit"))
        XCTAssertFalse(source.contains("singleWindowAspectRatio"))
        XCTAssertEqual(decoded.niri.singleWindowFit.serialized, "container_primary_span")
        XCTAssertEqual(decoded.dwindle.singleWindowFit.serialized, "1280x720")
        XCTAssertEqual(decoded.monitorNiriSettings.first?.singleWindowFit?.serialized, "container_primary_span")
        XCTAssertEqual(decoded.monitorDwindleSettings.first?.singleWindowFit?.serialized, "1024x768")
    }

    func testUnknownSingleWindowAspectRatioKeysAreRejected() throws {
        for section in ["niri", "dwindle", "monitorNiriOverrides", "monitorDwindleOverrides"] {
            let isList = section.hasPrefix("monitor")
            let row = "{ singleWindowAspectRatio = 'fill', monitorName = 'Display' }"
            let value = isList ? "{ \(row) }" : "{ singleWindowAspectRatio = 'fill' }"
            let expected = section + (isList ? "[0]" : "") + ".singleWindowAspectRatio"
            let source = Data("return { \(section) = \(value) }".utf8)
            XCTAssertThrowsError(try SettingsLuauDocument(source)) { error in
                XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription)
            }
        }
    }
}

final class DwindleSingleWindowFitEngineTests: XCTestCase {
    private struct Fixture {
        let engine: DwindleLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let token: WindowToken
    }

    private func makeSingleWindowFixture() -> Fixture {
        let engine = DwindleLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, activeWindowFrame: nil)
        return Fixture(engine: engine, workspaceId: workspaceId, token: token)
    }

    func testFullScreenFillsTheScreen() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.settings.singleWindowFit = SingleWindowFit(mode: .fill)
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)

        let frame = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)[fixture.token]

        XCTAssertEqual(frame, screen)
    }

    func testCustomSizeIsCenteredAndFinite() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.settings.singleWindowFit = SingleWindowFit(mode: .custom, width: 1920, height: 1080)
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)

        let frame = fixture.engine.calculateLayout(for: fixture.workspaceId, screen: screen)[fixture.token]

        XCTAssertEqual(frame, CGRect(x: 320, y: 180, width: 1920, height: 1080))
        XCTAssertEqual(frame?.height.isFinite, true)
    }

    func testFillUsesBorderSafeFrameWhileFullscreenUsesFullscreenFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.settings.singleWindowFit = SingleWindowFit(mode: .fill)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let borderSafeFillFrame = CGRect(x: 8, y: 8, width: 1264, height: 784)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)

        let fillFrame = fixture.engine.calculateLayout(
            for: fixture.workspaceId,
            screen: workingFrame,
            borderSafeFillScreen: borderSafeFillFrame,
            fullscreenScreen: fullscreenFrame
        )[fixture.token]
        _ = fixture.engine.toggleFullscreen(in: fixture.workspaceId)
        let fullscreenResult = fixture.engine.calculateLayout(
            for: fixture.workspaceId,
            screen: workingFrame,
            borderSafeFillScreen: borderSafeFillFrame,
            fullscreenScreen: fullscreenFrame
        )[fixture.token]

        XCTAssertEqual(fillFrame, borderSafeFillFrame)
        XCTAssertEqual(fullscreenResult, fullscreenFrame)
    }

    func testInvalidCustomFitUsesBorderSafeFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.settings.singleWindowFit = SingleWindowFit(mode: .custom, width: .infinity, height: 600)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let borderSafeFillFrame = CGRect(x: 8, y: 8, width: 1264, height: 784)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)

        let frame = fixture.engine.calculateLayout(
            for: fixture.workspaceId,
            screen: workingFrame,
            borderSafeFillScreen: borderSafeFillFrame,
            fullscreenScreen: fullscreenFrame
        )[fixture.token]
        XCTAssertEqual(frame, borderSafeFillFrame)
    }

    func testCustomFitStaysBoundedByWorkingFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.settings.singleWindowFit = SingleWindowFit(mode: .custom, width: 800, height: 600)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)

        let frame = fixture.engine.calculateLayout(
            for: fixture.workspaceId,
            screen: workingFrame,
            fullscreenScreen: fullscreenFrame
        )[fixture.token]

        XCTAssertEqual(frame, CGRect(x: 224, y: 96, width: 800, height: 600))
    }

    func testFullscreenLeafInMultiWindowLayoutUsesFullscreenLayoutFrame() {
        let engine = DwindleLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let first = WindowToken(pid: 1, windowId: 1)
        let second = WindowToken(pid: 2, windowId: 2)
        _ = engine.addWindow(token: first, to: workspaceId, activeWindowFrame: nil)
        _ = engine.addWindow(token: second, to: workspaceId, activeWindowFrame: nil)
        _ = engine.toggleFullscreen(in: workspaceId)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)

        let frames = engine.calculateLayout(
            for: workspaceId,
            screen: workingFrame,
            fullscreenScreen: fullscreenFrame
        )

        XCTAssertEqual(frames[second], fullscreenFrame)
        XCTAssertNotEqual(frames[first], fullscreenFrame)
    }
}

final class NiriSingleWindowFitEngineTests: XCTestCase {
    private struct Fixture {
        let engine: NiriLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let token: WindowToken
        let window: NiriWindow
    }

    private func makeSingleWindowFixture() -> Fixture {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 1, windowId: 1)
        let window = engine.addWindow(
            token: token,
            to: workspaceId,
            afterSelection: nil
        )
        return Fixture(engine: engine, workspaceId: workspaceId, token: token, window: window)
    }

    func testPercentageUsesSingleWindowAreaAlongStripWithoutSubtractingAnotherGap() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .percentage, percentage: 60)
        let working = CGRect(x: 12, y: 8, width: 1224, height: 776)
        let area = WorkingAreaContext(
            workingFrame: working,
            singleWindowFrame: CGRect(x: 24, y: 16, width: 1200, height: 760),
            borderSafeFillFrame: CGRect(x: 8, y: 8, width: 1264, height: 784),
            viewFrame: CGRect(x: 0, y: 0, width: 1280, height: 800),
            scale: 2
        )
        for (orientation, expected) in [
            (Monitor.Orientation.horizontal, CGRect(x: 264, y: 16, width: 720, height: 760)),
            (.vertical, CGRect(x: 24, y: 168, width: 1200, height: 456))
        ] {
            let frame = fixture.engine.calculateLayout(
                state: ViewportState(),
                workspaceId: fixture.workspaceId,
                monitorFrame: working,
                gaps: (horizontal: 12, vertical: 8),
                workingArea: area,
                orientation: orientation
            )[fixture.token]
            XCTAssertEqual(frame, expected)
        }
    }

    func testFillUsesBorderSafeFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .fill)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let borderSafeFillFrame = CGRect(x: 8, y: 8, width: 1264, height: 784)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            borderSafeFillFrame: borderSafeFillFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )

        let frame = fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]

        XCTAssertEqual(frame, borderSafeFillFrame)
        XCTAssertEqual(fixture.window.sizingMode, .normal)
    }

    func testInvalidCustomFitUsesBorderSafeFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 0, height: 600)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let borderSafeFillFrame = CGRect(x: 8, y: 8, width: 1264, height: 784)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            borderSafeFillFrame: borderSafeFillFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )

        let frame = fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]
        XCTAssertEqual(frame, borderSafeFillFrame)
    }

    func testFullscreenSizingUsesFullscreenLayoutFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.window.sizingMode = .fullscreen
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )

        let frame = fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]

        XCTAssertEqual(frame, fullscreenFrame)
    }

    func testMaximizedSizingUsesBorderSafeFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.window.sizingMode = .maximized
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let borderSafeFillFrame = CGRect(x: 8, y: 8, width: 1264, height: 784)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            borderSafeFillFrame: borderSafeFillFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )

        let frame = fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]

        XCTAssertEqual(frame, borderSafeFillFrame)
    }

    func testCustomFitStaysBoundedByWorkingFrame() {
        let fixture = makeSingleWindowFixture()
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 800, height: 600)
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )

        let frame = fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]

        XCTAssertEqual(frame, CGRect(x: 224, y: 96, width: 800, height: 600))
    }

    func testManualSingleWindowWidthStaysBoundedByWorkingFrame() throws {
        let fixture = makeSingleWindowFixture()
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .fill)
        let column = try XCTUnwrap(fixture.engine.columns(in: fixture.workspaceId).first)
        column.hasManualSingleWindowWidthOverride = true
        column.cachedWidth = 700
        let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
        let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )

        let frame = fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]

        XCTAssertEqual(frame, CGRect(x: 274, y: 16, width: 700, height: 760))
    }

    func testHiddenPlacementKeepsOnePointReveal() {
        let monitor = HiddenPlacementMonitorContext(
            id: Monitor.ID(displayId: 1),
            frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1280, height: 760)
        )
        let size = CGSize(width: 400, height: 300)

        let placement = HiddenWindowPlacementResolver(
            monitor: monitor,
            monitors: [monitor]
        ).placement(
            for: size,
            requestedEdge: .maximum,
            orthogonalOrigin: 40,
            baseReveal: 1,
            orientation: .horizontal
        )
        let frame = placement.frame(for: size)

        XCTAssertEqual(frame.minX, monitor.visibleFrame.maxX - 1.0)
        XCTAssertEqual(frame.minY, 40)
        XCTAssertEqual(frame.width, size.width)
        XCTAssertEqual(frame.height, size.height)
    }
}

final class NiriSingleWindowMinimumSizeTests: XCTestCase {
    private let workingFrame = CGRect(x: 24, y: 16, width: 1200, height: 760)
    private let fullscreenFrame = CGRect(x: 0, y: 0, width: 1280, height: 800)

    private struct Fixture {
        let engine: NiriLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let token: WindowToken
        let column: NiriContainer
    }

    private func makeFixture(minWidth: CGFloat, minHeight: CGFloat) -> Fixture {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        engine.updateWindowConstraints(
            for: token,
            constraints: WindowSizeConstraints(
                minSize: CGSize(width: minWidth, height: minHeight),
                maxSize: .zero,
                isFixed: false
            ),
            in: workspaceId,
            motion: .enabled
        )
        return Fixture(
            engine: engine,
            workspaceId: workspaceId,
            token: token,
            column: engine.columns(in: workspaceId)[0]
        )
    }

    private func layoutFrame(_ fixture: Fixture) -> CGRect? {
        let area = WorkingAreaContext(
            workingFrame: workingFrame,
            fullscreenLayoutFrame: fullscreenFrame,
            viewFrame: fullscreenFrame,
            scale: 1
        )
        return fixture.engine.calculateLayout(
            state: ViewportState(),
            workspaceId: fixture.workspaceId,
            monitorFrame: workingFrame,
            gaps: (horizontal: 12, vertical: 12),
            workingArea: area,
            orientation: .horizontal
        )[fixture.token]
    }

    func testFillFitExpandsToOversizedMin() throws {
        let fixture = makeFixture(minWidth: 1300, minHeight: 900)
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .fill)

        let frame = try XCTUnwrap(layoutFrame(fixture))

        XCTAssertEqual(frame.width, 1300)
        XCTAssertEqual(frame.height, 900)
    }

    func testCustomFitIsFlooredToMin() throws {
        let fixture = makeFixture(minWidth: 600, minHeight: 500)
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .custom, width: 400, height: 300)

        let frame = try XCTUnwrap(layoutFrame(fixture))

        XCTAssertEqual(frame.width, 600)
        XCTAssertEqual(frame.height, 500)
    }

    func testPercentageExpandsAroundCenterToRespectMinimumWidth() {
        let fixture = makeFixture(minWidth: 1000, minHeight: 1)
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .percentage, percentage: 75)

        XCTAssertEqual(layoutFrame(fixture), CGRect(x: 124, y: 16, width: 1000, height: 760))
    }

    func testManualWidthOverrideIsFlooredToMin() throws {
        let fixture = makeFixture(minWidth: 1000, minHeight: 1)
        fixture.engine.singleWindowFit = SingleWindowFit(mode: .fill)
        fixture.column.hasManualSingleWindowWidthOverride = true
        fixture.column.cachedWidth = 300

        let frame = try XCTUnwrap(layoutFrame(fixture))

        XCTAssertEqual(frame.width, 1000)
    }
}
