// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class OverviewCameraTests: XCTestCase {
    private typealias Fixture = OverviewMapFixture

    private func layout(anchoredOn room: Int, zoom: CGFloat = 1) -> OverviewLayout {
        var fixture = Fixture()
        fixture.addNiri("Code", shares: [0.5, 0.5, 0.5, 0.5], scrolledBy: 0.5)
        fixture.addDwindle("Design", tiles: [
            CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        ])
        fixture.addNiri("Trip", shares: [0.6])
        fixture.addEmpty()
        var layout = fixture.layout(zoom: zoom)
        layout.settleRestFrames(anchorWorkspaceId: fixture.items[room].id)
        return layout
    }

    func testBlocksTravelExactlyWithTheirWindows() {
        for room in 0 ... 3 {
            for zoom: CGFloat in [1, 2] {
                let layout = layout(anchoredOn: room, zoom: zoom)
                for progress in [0, 0.3, 0.85, 1.0] {
                    let camera = CATransform3DGetAffineTransform(
                        OverviewRenderGeometry.cameraTransform(for: layout, progress: progress)
                    )
                    let slack = CGFloat.rounding(operations: 64, at: Fixture.display.width * 20)
                    let anchor = layout.workspaceSections[room]
                    let shown = anchor.visibleFrame.applying(camera)
                    XCTAssertEqual(
                        shown.minX, anchor.visibleFrame.minX * progress, accuracy: slack
                    )
                    XCTAssertEqual(
                        shown.width, anchor.viewportFrame.width * (1 - progress) + anchor.visibleFrame.width * progress,
                        accuracy: slack
                    )
                    for section in layout.workspaceSections {
                        for window in section.windows {
                            let expected = window.interpolatedFrame(progress: progress)
                            let moved = window.overviewFrame.applying(camera)
                            let rim = section.workspaceId == anchor.workspaceId
                                ? layout.metrics.spacing / 2 * shown.width / anchor.visibleFrame.width : 0
                            XCTAssertEqual(moved.midX, expected.midX, accuracy: slack)
                            XCTAssertEqual(moved.midY, expected.midY, accuracy: slack)
                            XCTAssertLessThanOrEqual(abs(moved.width - expected.width), 2 * rim + slack)
                            XCTAssertLessThanOrEqual(abs(moved.height - expected.height), 2 * rim + slack)
                        }
                    }
                }
            }
        }
    }

    func testWithoutAnAnchorTheMapStandsStill() {
        var layout = layout(anchoredOn: 0)
        layout.settleRestFrames(anchorWorkspaceId: nil)
        XCTAssertTrue(CATransform3DIsIdentity(OverviewRenderGeometry.cameraTransform(for: layout, progress: 0.4)))
    }

    func testOpeningAndClosingMoveBlocksAndNamesWithTheWindowsSpring() throws {
        for target in [1.0, 0] {
            let layout = layout(anchoredOn: 0)
            let (view, panel) = Fixture.view(layout)
            defer { panel.close() }
            let renderer = view.layerRenderer
            view.updateLayout(
                layout, state: target == 1 ? .opening : .closing(targetWindow: nil), searchQuery: "",
                selectedWindowHandle: nil
            )
            view.presentProgress(1 - target)
            view.updateLayer()
            let start = renderer.blocks.transform
            let transition = OverviewNativeTransition(
                generation: 1, startTime: CACurrentMediaTime(), from: 1 - target, to: target
            )
            renderer.installAnimation(
                transition, layout: layout, state: state(layout, progress: target),
                completion: completion()
            )

            let window = try XCTUnwrap(layout.allWindows.first)
            let windowSpring = try XCTUnwrap(
                renderer.windowLayers[window.handle]?.root.animation(forKey: "overview.position") as? CASpringAnimation
            )
            for layer in [renderer.blocks, renderer.headers] {
                let spring = try XCTUnwrap(layer.animation(forKey: "overview.transform") as? CASpringAnimation)
                XCTAssertEqual(spring.stiffness, windowSpring.stiffness)
                XCTAssertEqual(spring.duration, windowSpring.duration)
                XCTAssertTrue(CATransform3DEqualToTransform(
                    try XCTUnwrap(spring.fromValue as? NSValue).caTransform3DValue, start
                ))
                XCTAssertTrue(CATransform3DEqualToTransform(
                    layer.transform, OverviewRenderGeometry.cameraTransform(for: layout, progress: target)
                ))
            }
            renderer.cancelAnimation()
            for layer in [renderer.blocks, renderer.headers] {
                XCTAssertNil(layer.animation(forKey: "overview.transform"))
            }
        }
    }

    func testNamesLieOnTopOnlyWhileTheyFloatOverWindows() throws {
        var layout = layout(anchoredOn: 0, zoom: 3)
        XCTAssertEqual(Fixture.renderer(layout).headers.zPosition, 0)
        layout.scrollOffset = OverviewLayoutCalculator.clampedScrollOffset(CGPoint(x: 0, y: -200), layout: layout)
        XCTAssertLessThan(layout.scrollOffset.y, 0)
        let renderer = Fixture.renderer(layout)
        XCTAssertGreaterThan(renderer.headers.zPosition, 0)
        renderer.updatePresentation(layout, state: state(layout, progress: 0.5))
        XCTAssertEqual(renderer.headers.zPosition, 0)
    }

    private func state(_ layout: OverviewLayout, progress: Double) -> OverviewRenderState {
        OverviewRenderState(
            searchQuery: "", selectedWindowHandle: nil, hoveredWindowHandle: nil, closeButtonHovered: false,
            progress: progress, bounds: layout.viewportFrame, palette: .default
        )
    }

    private func completion() -> OverviewAnimationCompletion {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OverviewCamera")
        let overview = OverviewController(wmController: controller, motionPolicy: controller.motionPolicy)
        return OverviewAnimationCompletion(
            animator: OverviewAnimator(controller: overview, animationInstaller: nil), displayId: 1, generation: 1
        )
    }
}
