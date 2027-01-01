// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMShellCore
import QuartzCore
import Synchronization
import XCTest

@MainActor
final class ShellLayerSceneCommitTests: XCTestCase {
    func testHeldCommitsReplaceASurfaceWithoutShowingItEmpty() throws {
        let container = CALayer()
        let scene = ShellLayerScene(container: container, scale: 2)
        func shown() -> CALayer? {
            ShellLayerScene.engineQueue.sync { container.sublayers?.first }
        }
        scene.submit([.insert(slot: 0, parent: -1, kind: .box, after: -1)], animated: false)
        let original = try XCTUnwrap(shown())

        scene.holdCommits()
        scene.submit([.clearExits, .remove(slot: 0)], animated: false)
        XCTAssertTrue(shown() === original)
        scene.submit([.insert(slot: 0, parent: -1, kind: .box, after: -1)], animated: false)
        XCTAssertTrue(shown() === original)
        scene.releaseCommits()
        let replacement = try XCTUnwrap(shown())
        XCTAssertFalse(replacement === original)
        XCTAssertNil(original.superlayer)
    }

    func testRedrawingAWidgetNeverCommitsItEmpty() throws {
        let widget = try ShellRenderedWidget(name: "box", source: """
        function render()
            return ui.box{ w = 10, h = 10, fill = "accent" }
        end
        """)
        widget.render(ShellBarData())
        let surface = widget.surface
        let instance = ShellWidgetHost.InstanceState()
        instance.surface = surface
        instance.nodes = widget.barTree()
        let scene = surface.scene
        let drawn = Mutex<[Bool]>([])
        surface.onMove = {
            ShellLayerScene.engineQueue.async {
                let isDrawn = scene.container.sublayers?.isEmpty == false
                drawn.withLock { $0.append(isDrawn) }
            }
        }
        let original = ShellLayerScene.engineQueue.sync { scene.container.sublayers?.first }
        XCTAssertNotNil(original)

        instance.redraw(text: widget.text)
        ShellLayerScene.engineQueue.sync {}

        let states = drawn.withLock { $0 }
        XCTAssertFalse(states.isEmpty)
        XCTAssertFalse(states.contains(false))
        XCTAssertFalse(ShellLayerScene.engineQueue.sync { scene.container.sublayers?.first } === original)
    }
}
