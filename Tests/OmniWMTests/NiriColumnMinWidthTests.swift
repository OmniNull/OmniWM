// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

final class NiriColumnMinWidthTests: XCTestCase {
    private let workingFrame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private let gaps: CGFloat = 12

    private func makeSingleWindowEngine() -> (NiriLayoutEngine, WorkspaceDescriptor.ID, WindowToken, NiriContainer) {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        let column = engine.columns(in: workspaceId)[0]
        return (engine, workspaceId, token, column)
    }

    private func minConstraints(width: CGFloat = 1, height: CGFloat = 1) -> WindowSizeConstraints {
        WindowSizeConstraints(
            minSize: CGSize(width: width, height: height),
            maxSize: .zero,
            isFixed: false
        )
    }

    func testBalanceSizesRespectsMinWidth() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .enabled
        )

        XCTAssertTrue(
            engine.balanceSizes(
                in: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            )
        )
        XCTAssertEqual(column.cachedWidth, 800)
    }

    func testSetContainerPrimarySpanBelowMinSettlesAtMin() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .enabled
        )
        var state = ViewportState()

        engine.setContainerPrimarySpan(
            column,
            change: .setFixed(200),
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )

        XCTAssertEqual(column.cachedWidth, 800)
    }

    private let quarterIndex = 0
    private let thirdIndex = 1
    private let halfIndex = 2

    private func makeColumnWithMinimumAboveTwoPresets() throws -> (
        engine: NiriLayoutEngine, workspaceId: WorkspaceDescriptor.ID, column: NiriContainer,
        presetWidths: [CGFloat], minWidth: CGFloat
    ) {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        _ = engine.addWindow(token: WindowToken(pid: 1, windowId: 2), to: workspaceId, afterSelection: nil)
        let column = try XCTUnwrap(engine.columns(in: workspaceId).first)
        let presets: [PresetSize] = [.proportion(0.25), .proportion(1.0 / 3.0), .proportion(0.5)]
        engine.presetContainerPrimarySpans = presets
        let presetWidths = presets.map {
            column.resolvedWidthPixels(
                $0.asProportionalSize, availableSpan: workingFrame.width, gaps: gaps, contentInset: 0
            )
        }
        let minWidth = (presetWidths[thirdIndex] + presetWidths[halfIndex]) / 2
        engine.updateWindowConstraints(
            for: token, constraints: minConstraints(width: minWidth), in: workspaceId, motion: .disabled
        )
        column.width = presets[quarterIndex].asProportionalSize
        column.presetWidthIdx = quarterIndex
        column.cachedWidth = 0
        return (engine, workspaceId, column, presetWidths, minWidth)
    }

    private func horizontalContext(
        _ workspaceId: WorkspaceDescriptor.ID,
        motion: MotionSnapshot = .disabled
    ) -> NiriInteractionContext {
        NiriInteractionContext(
            workspaceId: workspaceId, motion: motion, workingFrame: workingFrame, gaps: gaps, orientation: .horizontal
        )
    }

    func testPresetCycleSkipsPresetsThatResolveToTheCurrentWidth() throws {
        let (engine, workspaceId, column, presetWidths, minWidth) = try makeColumnWithMinimumAboveTwoPresets()
        let context = horizontalContext(workspaceId)
        var state = ViewportState()

        engine.toggleContainerPrimarySpan(column, forwards: true, context: context, state: &state)
        XCTAssertEqual(column.presetWidthIdx, halfIndex)
        XCTAssertEqual(column.cachedWidth, presetWidths[halfIndex])

        engine.toggleContainerPrimarySpan(column, forwards: false, context: context, state: &state)
        XCTAssertEqual(column.presetWidthIdx, thirdIndex)
        XCTAssertEqual(column.cachedWidth, minWidth)

        engine.toggleContainerPrimarySpan(column, forwards: false, context: context, state: &state)
        XCTAssertEqual(column.presetWidthIdx, halfIndex)
        XCTAssertEqual(column.cachedWidth, presetWidths[halfIndex])
    }

    func testCentreCycleSkipsPresetsThatResolveToTheCurrentWidth() throws {
        let (engine, workspaceId, column, presetWidths, _) = try makeColumnWithMinimumAboveTwoPresets()
        var state = ViewportState()

        engine.cycleColumnSpanAroundCentre(
            column, forwards: true, context: horizontalContext(workspaceId), state: &state
        )

        XCTAssertNotNil(column.centreCycle)
        XCTAssertEqual(column.presetWidthIdx, halfIndex)
        XCTAssertEqual(column.cachedWidth, presetWidths[halfIndex])
    }

    func testPresetReversalBeforeAWidthTickComparesWithTheTarget() throws {
        let (engine, workspaceId, column, presetWidths, minWidth) = try makeColumnWithMinimumAboveTwoPresets()
        let context = horizontalContext(workspaceId, motion: .enabled)
        var state = ViewportState()

        engine.toggleContainerPrimarySpan(column, forwards: true, context: context, state: &state)
        XCTAssertEqual(column.targetWidth, presetWidths[halfIndex])
        engine.toggleContainerPrimarySpan(column, forwards: false, context: context, state: &state)

        XCTAssertEqual(column.presetWidthIdx, thirdIndex)
        XCTAssertEqual(column.targetWidth, minWidth)
    }

    func testStalePresetIndexCyclesFromTheRestoredWidth() throws {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        _ = engine.addWindow(token: WindowToken(pid: 1, windowId: 1), to: workspaceId, afterSelection: nil)
        _ = engine.addWindow(token: WindowToken(pid: 1, windowId: 2), to: workspaceId, afterSelection: nil)
        let column = try XCTUnwrap(engine.columns(in: workspaceId).first)
        let savedPresetCount = 3
        let presets: [PresetSize] = [.proportion(0.25), .proportion(0.5)]
        let restoredWidthAboveBothPresets = ProportionalSize.proportion(0.75)
        engine.presetContainerPrimarySpans = presets
        column.width = restoredWidthAboveBothPresets
        column.presetWidthIdx = savedPresetCount - 1
        column.cachedWidth = 0
        var state = ViewportState()

        engine.toggleContainerPrimarySpan(
            column, forwards: true, context: horizontalContext(workspaceId), state: &state
        )

        XCTAssertEqual(column.presetWidthIdx, presets.startIndex)
        XCTAssertEqual(column.width, presets[presets.startIndex].asProportionalSize)
    }

    private func makeColumnWithAnExcludedWideMember() throws -> (
        engine: NiriLayoutEngine, workspaceId: WorkspaceDescriptor.ID, column: NiriContainer,
        presetWidths: [CGFloat]
    ) {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let shown = engine.addWindow(token: WindowToken(pid: 1, windowId: 1), to: workspaceId, afterSelection: nil)
        let excluded = engine.addWindow(token: WindowToken(pid: 1, windowId: 2), to: workspaceId, afterSelection: nil)
        _ = engine.addWindow(token: WindowToken(pid: 2, windowId: 3), to: workspaceId, afterSelection: nil)
        let column = try XCTUnwrap(engine.findColumn(containing: shown, in: workspaceId))
        var state = ViewportState()
        XCTAssertTrue(engine.consumeWindow(
            excluded, into: column, enteringFrom: .right, context: horizontalContext(workspaceId), state: &state
        ))
        let presets: [PresetSize] = [.proportion(0.25), .proportion(1.0 / 3.0), .proportion(0.5)]
        engine.presetContainerPrimarySpans = presets
        let presetWidths = presets.map {
            column.resolvedWidthPixels(
                $0.asProportionalSize, availableSpan: workingFrame.width, gaps: gaps, contentInset: 0
            )
        }
        engine.updateWindowConstraints(
            for: excluded.token,
            constraints: minConstraints(width: presetWidths[thirdIndex]),
            in: workspaceId,
            motion: .disabled
        )
        engine.setProjectionExclusions([excluded.token], in: workspaceId)
        column.width = presets[halfIndex].asProportionalSize
        column.presetWidthIdx = halfIndex
        column.cachedWidth = 0
        return (engine, workspaceId, column, presetWidths)
    }

    func testPresetCycleKeepsItsNextStopWhileAWiderMemberIsExcludedFromProjection() throws {
        let (engine, workspaceId, column, presetWidths) = try makeColumnWithAnExcludedWideMember()
        let context = horizontalContext(workspaceId)
        var state = ViewportState()

        engine.toggleContainerPrimarySpan(column, forwards: false, context: context, state: &state)
        engine.toggleContainerPrimarySpan(column, forwards: false, context: context, state: &state)

        XCTAssertEqual(column.presetWidthIdx, quarterIndex)
        let span = try XCTUnwrap(engine.columnScreenSpan(column, context: context, state: state))
        XCTAssertEqual(span.upperBound - span.lowerBound, presetWidths[quarterIndex])
    }

    func testCentreCycleKeepsItsNextStopWhileAWiderMemberIsExcludedFromProjection() throws {
        let (engine, workspaceId, column, presetWidths) = try makeColumnWithAnExcludedWideMember()
        let context = horizontalContext(workspaceId)
        var state = ViewportState()

        engine.cycleColumnSpanAroundCentre(column, forwards: false, context: context, state: &state)
        engine.cycleColumnSpanAroundCentre(column, forwards: false, context: context, state: &state)

        XCTAssertNotNil(column.centreCycle)
        XCTAssertEqual(column.presetWidthIdx, quarterIndex)
        let span = try XCTUnwrap(engine.columnScreenSpan(column, context: context, state: state))
        XCTAssertEqual(span.upperBound - span.lowerBound, presetWidths[quarterIndex])
    }

    func testTabbedFixedPrimarySpanUsesOuterContainerPixels() throws {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        let second = engine.addWindow(
            token: WindowToken(pid: 2, windowId: 2),
            to: workspaceId,
            afterSelection: nil
        )
        var state = ViewportState()
        XCTAssertTrue(
            engine.consumeWindow(
                second,
                into: column,
                enteringFrom: .right,
                context: .init(
                    workspaceId: workspaceId,
                    motion: .disabled,
                    workingFrame: workingFrame,
                    gaps: gaps,
                    orientation: .horizontal
                ),
                state: &state
            )
        )
        engine.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
        engine.renderStyle.tabIndicatorWidth = 30
        column.displayMode = .tabbed

        engine.setContainerPrimarySpan(
            column,
            change: .setFixed(500),
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )

        let frame = try XCTUnwrap(
            engine.calculateLayout(
                state: state,
                workspaceId: workspaceId,
                monitorFrame: workingFrame,
                gaps: (horizontal: gaps, vertical: gaps),
                orientation: .horizontal
            )[token]
        )

        XCTAssertEqual(column.width, .fixed(500))
        XCTAssertEqual(column.cachedWidth, 500)
        XCTAssertEqual(frame.width, 470)
    }

    func testTabbedFixedPrimarySpanPresetsCycleByOuterContainerPixels() {
        let (engine, workspaceId, _, column) = makeSingleWindowEngine()
        engine.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
        engine.renderStyle.tabIndicatorWidth = 30
        engine.presetContainerPrimarySpans = [.fixed(480), .fixed(520)]
        column.displayMode = .tabbed
        column.width = .fixed(500)
        column.cachedWidth = 500
        column.presetWidthIdx = nil
        var state = ViewportState()

        engine.toggleContainerPrimarySpan(
            column,
            forwards: true,
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )

        XCTAssertEqual(column.width, .fixed(520))
        XCTAssertEqual(column.cachedWidth, 520)
        XCTAssertEqual(column.presetWidthIdx, 1)
    }

    func testTabbedContentConstraintsIncludeRailInOuterWidth() throws {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
        engine.renderStyle.tabIndicatorWidth = 30
        column.displayMode = .tabbed
        engine.updateWindowConstraints(
            for: token,
            constraints: WindowSizeConstraints(
                minSize: CGSize(width: 400, height: 1),
                maxSize: CGSize(width: 600, height: 0),
                isFixed: false
            ),
            in: workspaceId,
            motion: .enabled
        )
        var state = ViewportState()

        engine.setContainerPrimarySpan(
            column,
            change: .setFixed(200),
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )
        var frame = try XCTUnwrap(
            engine.calculateLayout(
                state: state,
                workspaceId: workspaceId,
                monitorFrame: workingFrame,
                gaps: (horizontal: gaps, vertical: gaps),
                orientation: .horizontal
            )[token]
        )

        XCTAssertEqual(column.cachedWidth, 430)
        XCTAssertEqual(frame.width, 400)

        engine.setContainerPrimarySpan(
            column,
            change: .setFixed(900),
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )
        frame = try XCTUnwrap(
            engine.calculateLayout(
                state: state,
                workspaceId: workspaceId,
                monitorFrame: workingFrame,
                gaps: (horizontal: gaps, vertical: gaps),
                orientation: .horizontal
            )[token]
        )

        XCTAssertEqual(column.cachedWidth, 630)
        XCTAssertEqual(frame.width, 600)
    }

    func testEnteringTabbedModeReclampsCachedOuterWidth() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.renderStyle.tabIndicatorWidth = 30
        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 400),
            in: workspaceId,
            motion: .enabled
        )
        column.width = .fixed(200)
        column.cachedWidth = 400

        XCTAssertTrue(
            engine.setColumnDisplay(
                .tabbed,
                for: column,
                in: workspaceId,
                motion: .disabled,
                orientation: .horizontal
            )
        )

        XCTAssertEqual(column.cachedWidth, 430)
    }

    func testTabbedConstraintArrivalReclampsOuterWidth() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.renderStyle.tabIndicatorWidth = 30
        column.displayMode = .tabbed
        column.cachedWidth = 500

        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 600),
            in: workspaceId,
            motion: .enabled
        )

        XCTAssertEqual(column.settledWidth, 630)
    }

    func testOversizedMinWidthIsKeptBeyondWorkArea() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 2000),
            in: workspaceId,
            motion: .enabled
        )

        column.resolveAndCacheWidth(workingAreaWidth: workingFrame.width, gaps: gaps)

        XCTAssertEqual(column.cachedWidth, 2000)
    }

    func testToggleFullWidthRestoreRespectsMin() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .enabled
        )
        var state = ViewportState()

        engine.toggleContainerFullPrimarySpan(
            column,
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )
        XCTAssertGreaterThanOrEqual(column.cachedWidth, 800)

        engine.toggleContainerFullPrimarySpan(
            column,
            context: .init(
                workspaceId: workspaceId,
                motion: .disabled,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: .horizontal
            ),
            state: &state
        )
        XCTAssertEqual(column.cachedWidth, 800)
    }

    func testConstraintArrivalRetargetsActiveAnimationWithoutSnapping() throws {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        column.resolveAndCacheWidth(workingAreaWidth: workingFrame.width, gaps: gaps)
        let widthBeforeConstraint = column.cachedWidth

        column.animateWidthTo(
            newWidth: 400,
            clock: nil,
            config: .niriWindowMovement,
            displayRefreshRate: 60,
            animated: true
        )
        XCTAssertEqual(column.targetWidth, 400)

        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .enabled
        )

        XCTAssertEqual(column.targetWidth, 800)
        XCTAssertEqual(column.cachedWidth, widthBeforeConstraint)

        let spring = try XCTUnwrap(column.widthAnimation)
        _ = column.tickWidthAnimation(at: (spring.startTime + spring.duration).nextUp)
        XCTAssertEqual(column.cachedWidth, 800)
    }

    func testConstraintArrivalGrowsTheColumnWithAnAnimationWhileMotionIsOn() throws {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        column.resolveAndCacheWidth(workingAreaWidth: workingFrame.width, gaps: gaps)
        let widthBeforeConstraint = column.cachedWidth
        XCTAssertLessThan(widthBeforeConstraint, 800)

        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .enabled
        )

        XCTAssertEqual(column.targetWidth, 800)
        XCTAssertEqual(column.cachedWidth, widthBeforeConstraint)

        let spring = try XCTUnwrap(column.widthAnimation)
        _ = column.tickWidthAnimation(at: (spring.startTime + spring.duration).nextUp)
        XCTAssertEqual(column.cachedWidth, 800)
    }

    func testConstraintArrivalWithMotionOffReclampsImmediately() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        column.resolveAndCacheWidth(workingAreaWidth: workingFrame.width, gaps: gaps)
        XCTAssertLessThan(column.cachedWidth, 800)

        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .disabled
        )

        XCTAssertNil(column.targetWidth)
        XCTAssertEqual(column.cachedWidth, 800)
    }

    func testConstraintArrivalWithAnimationsDisabledSnapsActiveAnimation() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        column.resolveAndCacheWidth(workingAreaWidth: workingFrame.width, gaps: gaps)
        column.animateWidthTo(
            newWidth: 400,
            clock: nil,
            config: .niriWindowMovement,
            displayRefreshRate: 60,
            animated: true
        )
        XCTAssertEqual(column.targetWidth, 400)

        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(width: 800),
            in: workspaceId,
            motion: .disabled
        )

        XCTAssertNil(column.targetWidth)
        XCTAssertNil(column.widthAnimation)
        XCTAssertEqual(column.cachedWidth, 800)
    }

    func testTickFloorPreventsUndershootBelowMinClampedTarget() {
        var rawMinAcrossVelocities = CGFloat.greatestFiniteMagnitude
        for initialVelocity in [-8000.0, 8000.0] {
            let spring = SpringAnimation(
                from: 950,
                to: 800,
                initialVelocity: initialVelocity,
                startTime: 0,
                config: .niriWindowMovement,
                displayRefreshRate: 60
            )
            let (_, _, _, column) = makeSingleWindowEngine()
            column.cachedWidth = 950
            column.widthAnimation = spring
            column.targetWidth = 800

            var flooredMin = CGFloat.greatestFiniteMagnitude
            for tick in stride(from: 0.0, through: 1.0, by: 0.002) {
                rawMinAcrossVelocities = min(rawMinAcrossVelocities, CGFloat(spring.value(at: tick)))
                if column.widthAnimation != nil {
                    _ = column.tickWidthAnimation(at: tick)
                    flooredMin = min(flooredMin, column.cachedWidth)
                }
            }

            XCTAssertGreaterThanOrEqual(flooredMin, 800)
        }
        XCTAssertLessThan(rawMinAcrossVelocities, 800)
    }

    func testCachedHeightReclampedOnConstraintArrival() {
        let (engine, workspaceId, token, column) = makeSingleWindowEngine()
        column.cachedHeight = 300

        engine.updateWindowConstraints(
            for: token,
            constraints: minConstraints(height: 700),
            in: workspaceId,
            motion: .enabled
        )

        XCTAssertEqual(column.cachedHeight, 700)
    }
}
