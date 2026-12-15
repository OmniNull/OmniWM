// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class ShellIslandPanelTests: XCTestCase {
    func testEnvelopeUsesDisplayTopAndNotchCoordinates() {
        let display = monitor(notch: 500 ... 700, height: 32, scale: 2)
        let geometry = ShellIslandGeometry(monitor: display, size: CGSize(width: 600, height: 300))
        XCTAssertEqual(geometry.frame, CGRect(x: 300, y: 500, width: 600, height: 300))
        XCTAssertEqual(geometry.notch, CGRect(x: 200, y: 0, width: 200, height: 32))
        XCTAssertEqual(
            geometry.screenRect(CGRect(x: 200, y: 10, width: 80, height: 20)),
            CGRect(x: 500, y: 770, width: 80, height: 20)
        )
        let data = ShellIslandData(monitor: display, geometry: geometry, visible: true, fullscreen: false)
        XCTAssertEqual(data.size, geometry.frame.size)
        XCTAssertEqual(data.notch, geometry.notch)
        XCTAssertEqual(data.menuBar, 32)
        XCTAssertEqual(data.scale, 2)
    }

    func testEnvelopeFitsExternalDisplayWithoutInventingNotch() {
        let display = monitor()
        let geometry = ShellIslandGeometry(monitor: display, size: CGSize(width: 2000, height: 1200))
        XCTAssertEqual(geometry.frame, display.frame)
        XCTAssertNil(geometry.notch)
    }

    func testDisplaySizingExportsSafeBounds() {
        let display = monitor(notch: 500 ... 700, height: 32, scale: 2)
        var config = ShellIslandConfig()
        config.sizing = .display
        XCTAssertEqual(config.size(on: display), display.frame.size)
        let geometry = ShellIslandGeometry(monitor: display, size: config.size(on: display))
        let data = ShellIslandData(monitor: display, geometry: geometry, visible: true, fullscreen: false)
        XCTAssertEqual(data.usableRect, CGRect(x: 0, y: 32, width: 1200, height: 768))
        let tiny = ShellIslandGeometry(monitor: display, size: CGSize(width: 1, height: 1))
        let tinyData = ShellIslandData(monitor: display, geometry: tiny, visible: true, fullscreen: false)
        XCTAssertTrue(tinyData.usableRect.minX.isFinite)
        XCTAssertTrue(tinyData.usableRect.minY.isFinite)
        XCTAssertEqual(tinyData.usableRect.height, 0)
    }

    func testPanelDoesNotConstrainEnvelopeBelowMenuBar() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }
        let frame = CGRect(x: 300, y: 500, width: 600, height: 300)
        XCTAssertEqual(panel.constrainFrameRect(frame, to: nil), frame)
        XCTAssertTrue(panel.setEnvelope(frame))
        XCTAssertFalse(panel.setEnvelope(frame))
        XCTAssertEqual(panel.frame, frame)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.isVisible)
    }

    func testFractionalEnvelopeIsOnlyReappliedAfterPanelMoves() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }
        let envelope = CGRect(x: 300.5, y: 500, width: 600, height: 300)
        XCTAssertTrue(panel.setEnvelope(envelope))
        let appliedFrame = panel.frame
        XCTAssertFalse(panel.setEnvelope(envelope))

        panel.setFrame(appliedFrame.offsetBy(dx: 0, dy: -150), display: false)
        XCTAssertTrue(panel.setEnvelope(envelope))
        XCTAssertEqual(panel.frame, appliedFrame)
        XCTAssertFalse(panel.setEnvelope(envelope))
    }

    func testTemporaryMousePassThroughPreservesIslandHitTestingAndOpacity() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }
        panel.alphaValue = 0.6
        let opacity = panel.alphaValue

        panel.beginMousePassThrough()
        panel.beginMousePassThrough()
        XCTAssertEqual(panel.alphaValue, 0)
        XCTAssertFalse(panel.ignoresMouseEvents)

        panel.endMousePassThrough()
        XCTAssertEqual(panel.alphaValue, 0)
        panel.endMousePassThrough()
        XCTAssertEqual(panel.alphaValue, opacity)
        XCTAssertFalse(panel.ignoresMouseEvents)
    }

    func testPassThroughSkipsIslandOnlyWhereThePointIsTransparent() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }
        let frame = CGRect(x: 300, y: 500, width: 600, height: 300)
        let region = CGRect(x: frame.minX, y: frame.maxY - 40, width: 100, height: 40)
        panel.setEnvelope(frame)
        panel.paintedRegions = { [region] }
        panel.alphaValue = 0.6
        let opacity = panel.alphaValue
        panel.orderFrontRegardless()
        let transparent = ScreenCoordinateSpace.toWindowServer(point: frame.center)
        let painted = ScreenCoordinateSpace.toWindowServer(point: region.center)

        let skipped = ShellFocusPanel.beginMousePassThrough(at: transparent)
        XCTAssertFalse(skipped.contains { $0 === panel })
        XCTAssertEqual(panel.alphaValue, opacity)
        skipped.forEach { $0.endMousePassThrough() }

        let framing = ShellFocusPanel.beginMousePassThrough(at: transparent, includingTransparentContent: true)
        XCTAssertTrue(framing.contains { $0 === panel })
        XCTAssertEqual(panel.alphaValue, 0)
        let retried = ShellFocusPanel.beginMousePassThrough(
            at: transparent, includingTransparentContent: true, excluding: framing
        )
        XCTAssertFalse(retried.contains { $0 === panel })
        retried.forEach { $0.endMousePassThrough() }
        framing.forEach { $0.endMousePassThrough() }
        XCTAssertEqual(panel.alphaValue, opacity)

        let covering = ShellFocusPanel.beginMousePassThrough(at: painted)
        XCTAssertTrue(covering.contains { $0 === panel })
        XCTAssertEqual(panel.alphaValue, 0)
        covering.forEach { $0.endMousePassThrough() }
        XCTAssertEqual(panel.alphaValue, opacity)

        panel.paintedRegions = nil
        let unknown = ShellFocusPanel.beginMousePassThrough(at: transparent)
        XCTAssertTrue(unknown.contains { $0 === panel })
        unknown.forEach { $0.endMousePassThrough() }
    }

    func testPassThroughTraceRecordsNestedAlphaDepthAndRestoreOnlyWhileCapturing() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }

        MouseTrace.shared.beginCapture()
        MouseTrace.shared.endCapture()
        panel.beginMousePassThrough()
        panel.endMousePassThrough()
        XCTAssertFalse(MouseTrace.shared.dump().contains("pass.begin"))

        MouseTrace.shared.beginCapture()
        panel.beginMousePassThrough()
        panel.beginMousePassThrough()
        panel.endMousePassThrough()
        panel.endMousePassThrough()
        MouseTrace.shared.endCapture()

        assertOrdered([
            "pass.begin method=alpha depth=1",
            "pass.begin method=alpha depth=2",
            "pass.end method=alpha depth=1 restored=false",
            "pass.end method=alpha depth=0 restored=true"
        ], in: MouseTrace.shared.dump())
        XCTAssertFalse(panel.ignoresMouseEvents)
    }

    func testPassThroughTraceNamesMouseRoutingForOrdinaryPanels() {
        let panel = ShellFocusPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        defer { panel.close() }

        MouseTrace.shared.beginCapture()
        panel.beginMousePassThrough()
        panel.endMousePassThrough()
        MouseTrace.shared.endCapture()

        assertOrdered([
            "pass.begin method=ignore depth=1",
            "pass.end method=ignore depth=0"
        ], in: MouseTrace.shared.dump())
        XCTAssertFalse(MouseTrace.shared.dump().contains("method=alpha"))
        XCTAssertFalse(panel.ignoresMouseEvents)
    }

    private func assertOrdered(
        _ expected: [String], in dump: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let lines = dump.split(separator: "\n").map(String.init)
        var cursor = lines.startIndex
        for fragment in expected {
            guard let index = lines[cursor...].firstIndex(where: { $0.contains(fragment) }) else {
                return XCTFail("Missing ordered trace fragment: \(fragment)", file: file, line: line)
            }
            XCTAssertTrue(lines[index].contains("t_ns="), fragment, file: file, line: line)
            cursor = lines.index(after: index)
        }
    }

    func testDisplaySafeBoundsExcludeResolvedReservedChromeOnEveryEdge() {
        let display = Monitor(
            id: .init(displayId: 44), displayId: 44,
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 776), hasNotch: false, name: "Safe bounds"
        )
        let settings = WorkspaceBarSettings()
        settings.enabled = true
        settings.reserveLayoutSpace = true
        settings.height = 32
        let cases: [(WorkspaceBarPosition, CGRect)] = [
            (.belowMenuBar, CGRect(x: 0, y: 56, width: 1200, height: 744)),
            (.bottom, CGRect(x: 0, y: 24, width: 1200, height: 744)),
            (.left, CGRect(x: 32, y: 24, width: 1168, height: 776)),
            (.right, CGRect(x: 0, y: 24, width: 1168, height: 776))
        ]
        for (position, expected) in cases {
            settings.position = position
            let geometry = WorkspaceBarGeometry.resolve(
                monitor: display,
                resolved: settings.resolved(for: display),
                isVisible: true
            )
            let data = ShellIslandData(
                monitor: display, geometry: ShellIslandGeometry(monitor: display, size: display.frame.size),
                visible: true, fullscreen: false, reservedInsets: geometry.reservedInsets
            )
            XCTAssertEqual(data.usableRect, expected, position.rawValue)
        }
        settings.autoHide = true
        let hidden = WorkspaceBarGeometry.resolve(
            monitor: display,
            resolved: settings.resolved(for: display),
            isVisible: true
        )
        let data = ShellIslandData(
            monitor: display, geometry: ShellIslandGeometry(monitor: display, size: display.frame.size),
            visible: true, fullscreen: false, reservedInsets: hidden.reservedInsets
        )
        XCTAssertEqual(data.usableRect, CGRect(x: 0, y: 24, width: 1200, height: 776))
    }

    func testContentChangesPreserveEnvelopeAndRegistration() throws {
        let widget = try ShellRenderedWidget(name: "island", source: """
        function render(ctx)
            return ui.box{ w = ctx.data.vars.width or 50, h = 30, fill = "accent" }
        end
        """)
        widget.set("vars") { $0.map(0) }
        let scene = SurfaceScene()
        let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator(scene: scene))
        let island = ShellIsland(
            surface: widget.surface,
            monitor: monitor(),
            size: CGSize(width: 600, height: 300),
            registry: registry
        )
        defer { island.close() }
        let frame = island.panel.frame
        XCTAssertEqual(widget.surface.layout.core.rootLimit.width, 600)
        XCTAssertEqual(widget.surface.layout.core.rootLimit.height, 300)
        for width in [50, 400, 100] {
            widget.set("vars") { writer in
                writer.map(1)
                writer.key("width")
                writer.number(Double(width))
            }
            widget.render(ShellBarData())
            island.layoutSurface()
            XCTAssertEqual(island.panel.frame, frame)
            let expected = CGRect(x: frame.minX, y: frame.maxY - 30, width: CGFloat(width), height: 30)
            XCTAssertEqual(island.regions, [expected])
            XCTAssertTrue(island.panel.paintsContent(at: expected.center))
            XCTAssertFalse(island.panel.paintsContent(at: frame.center))
            XCTAssertEqual(scene.runtimeSnapshot().byKind[.shellIsland], 1)
            XCTAssertFalse(island.panel.isVisible)
        }
        island.update(monitor: monitor(), size: frame.size, visible: false, level: .mainMenu)
        XCTAssertEqual(island.panel.frame, frame)
        XCTAssertTrue(registry.visibleSurfaceIDs(kind: .shellIsland).isEmpty)
        island.close()
        XCTAssertEqual(scene.runtimeSnapshot().total, 0)
    }

    private func monitor(
        notch: ClosedRange<CGFloat>? = nil,
        height: CGFloat = 0,
        scale: CGFloat = 1
    ) -> Monitor {
        Monitor(
            id: .init(displayId: 43),
            displayId: 43,
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1200, height: 768),
            hasNotch: notch != nil,
            notchRange: notch,
            notchHeight: height,
            backingScale: scale,
            name: "Island test"
        )
    }
}
