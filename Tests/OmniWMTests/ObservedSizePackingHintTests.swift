// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ObservedSizePackingHintTests: XCTestCase {
    private struct Fixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let monitor: Monitor
        let tokens: [WindowToken]
        let frames: [WindowToken: CGRect]
    }

    private let workingHeight: CGFloat = 1564
    private let columnHeight: CGFloat = 1558

    func testDirectionalMovesWithoutLearnedEvidence() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        NiriLayoutTrace.shared.beginCapture()
        defer { NiriLayoutTrace.shared.endCapture() }

        XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: .right), .atWorkspaceEdge)
        XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
        XCTAssertEqual(fixture.controller.niriEngine?.columns(in: fixture.workspaceId).count, 1)

        let trace = NiriLayoutTrace.shared.dump()
        XCTAssertTrue(
            trace
                .contains("move ws=\(fixture.workspaceId.uuidString) right win=709202 outcome=atWorkspaceEdge")
        )
        XCTAssertTrue(
            trace
                .contains("move ws=\(fixture.workspaceId.uuidString) left win=709202 outcome=movedWithinWorkspace")
        )
    }

    func testDirectionalMoveSwapsColumnsWhenStackingDisabled() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        fixture.controller.settings.niri.moveWindowStacksIntoColumn = false
        let engine = try XCTUnwrap(fixture.controller.niriEngine)

        XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
        XCTAssertEqual(
            engine.columns(in: fixture.workspaceId).map { $0.windowNodes.map(\.token) },
            [[fixture.tokens[1]], [fixture.tokens[0]]]
        )
        XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: .left), .atWorkspaceEdge)
    }

    func testDirectionalMoveJoinsTabbedNeighborWhenStackingDisabled() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        fixture.controller.settings.niri.moveWindowStacksIntoColumn = false
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let tabbedColumn = try XCTUnwrap(engine.columns(in: fixture.workspaceId).first)
        fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.workspaceId) {
            tabbedColumn.displayMode = .tabbed
        }

        XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
        XCTAssertEqual(engine.columns(in: fixture.workspaceId).count, 1)
        XCTAssertTrue(engine.columns(in: fixture.workspaceId).first === tabbedColumn)
        XCTAssertEqual(Set(tabbedColumn.windowNodes.map(\.token)), Set(fixture.tokens))
        XCTAssertTrue(tabbedColumn.isTabbed)
    }

    func testDirectionalMoveKeepsHiddenSiblingInMovedColumnWhenStackingDisabled() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let engine = try XCTUnwrap(controller.niriEngine)
        let hiddenToken = fixture.tokens[0]
        let selectedToken = fixture.tokens[1]
        let selectedHandle = try XCTUnwrap(manager.handle(for: selectedToken))
        XCTAssertEqual(controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
        let selectedNode = try XCTUnwrap(engine.findNode(for: selectedToken, in: fixture.workspaceId))
        let column = try XCTUnwrap(engine.findColumn(containing: selectedNode, in: fixture.workspaceId))
        XCTAssertEqual(Set(column.windowNodes.map(\.token)), Set(fixture.tokens))

        let neighborToken = WindowToken(pid: 709_103, windowId: 709_203)
        _ = WindowAdmissionTestSupport.track(neighborToken, in: fixture.workspaceId, controller: controller)
        _ = try rebuild(fixture)
        let neighborNode = try XCTUnwrap(engine.findNode(for: neighborToken, in: fixture.workspaceId))
        let neighborColumn = try XCTUnwrap(engine.findColumn(containing: neighborNode, in: fixture.workspaceId))
        XCTAssertEqual(engine.columns(in: fixture.workspaceId).map(\.id), [column.id, neighborColumn.id])

        manager.setAppHidden(true, pid: hiddenToken.pid, source: .service)
        _ = try rebuild(fixture)
        XCTAssertTrue(engine.isExcludedFromProjection(hiddenToken, in: fixture.workspaceId))
        controller.settings.niri.moveWindowStacksIntoColumn = false

        let mutation = try XCTUnwrap(controller.niriLayoutHandler.moveWindow(
            handle: selectedHandle,
            direction: .right
        ).mutation)
        XCTAssertEqual(engine.columns(in: fixture.workspaceId).map(\.id), [neighborColumn.id, column.id])
        XCTAssertTrue(mutation.selectedHandle === selectedHandle)
        XCTAssertTrue(engine.isExcludedFromProjection(hiddenToken, in: fixture.workspaceId))

        manager.setAppHidden(false, pid: hiddenToken.pid, source: .service)
        _ = try rebuild(fixture)
        XCTAssertFalse(engine.isExcludedFromProjection(hiddenToken, in: fixture.workspaceId))
        XCTAssertEqual(engine.columns(in: fixture.workspaceId).map(\.id), [neighborColumn.id, column.id])
        XCTAssertEqual(
            Set(engine.projectedWindows(in: column, workspaceId: fixture.workspaceId).map(\.token)),
            Set(fixture.tokens)
        )
    }

    func testBoundedHeightGrowthBecomesHintAndKeepsStackedMoveFeasible() throws {
        for learnedCount in 1 ... 2 {
            let fixture = try makeFixture()
            defer { cleanup(fixture) }
            let controller = fixture.controller
            let engine = try XCTUnwrap(controller.niriEngine)
            for token in fixture.tokens.suffix(learnedCount) {
                try learnBoundedHeightGrowth(for: token, in: fixture)
            }

            let frames = try rebuild(fixture)
            for token in fixture.tokens.suffix(learnedCount) {
                let evidence = try XCTUnwrap(controller.workspaceManager.observedSizeEvidence(for: token))
                XCTAssertEqual(evidence.minSize, CGSize(width: 1, height: 1))
                XCTAssertEqual(
                    evidence.hints.height,
                    ObservedAxisHint(requested: columnHeight, observed: workingHeight)
                )
                XCTAssertNil(evidence.hints.width)
                let node = try XCTUnwrap(engine.findNode(for: token, in: fixture.workspaceId))
                XCTAssertEqual(node.constraints.minSize.height, 100)
                XCTAssertEqual(node.packingHints, evidence.hints)
                XCTAssertEqual(try XCTUnwrap(frames[token]).height, columnHeight)
                let window = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.axRef)
                XCTAssertNil(WindowAdmissionTestSupport.frameRequest(
                    controller.axManager.frameLedger,
                    pid: token.pid,
                    window: window,
                    frame: try XCTUnwrap(frames[token])
                ))
            }

            XCTAssertEqual(controller.niriLayoutHandler.moveWindow(direction: .right), .atWorkspaceEdge)
            XCTAssertEqual(controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
            XCTAssertEqual(engine.columns(in: fixture.workspaceId).count, 1)

            let stacked = try rebuild(fixture)
            let first = try XCTUnwrap(stacked[fixture.tokens[0]])
            let second = try XCTUnwrap(stacked[fixture.tokens[1]])
            XCTAssertEqual(first.height + second.height + 3 * 3, workingHeight)
            XCTAssertFalse(first.intersects(second))
        }
    }

    func testVerifiedSmallerWriteRelaxesOnlyContradictedEvidence() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let engine = try XCTUnwrap(controller.niriEngine)
        let token = try XCTUnwrap(fixture.tokens.last)
        let firstHandle = try XCTUnwrap(manager.handle(for: fixture.tokens[0]))
        let handle = try XCTUnwrap(manager.handle(for: token))
        let seeded = ObservedSizeEvidence(
            minSize: CGSize(width: 1, height: workingHeight),
            hints: ObservedPackingHints(
                width: ObservedAxisHint(requested: 1000, observed: 1010),
                height: ObservedAxisHint(requested: columnHeight, observed: workingHeight)
            )
        )
        XCTAssertTrue(manager.setObservedSizeEvidence(seeded, for: token))
        _ = try rebuild(fixture)
        XCTAssertTrue(controller.niriLayoutHandler.consumeWindowIntoColumn(containing: firstHandle).didMutate)
        XCTAssertEqual(
            engine.columns(in: fixture.workspaceId).map { $0.windowNodes.map(\.token) },
            [[token], [fixture.tokens[0]]]
        )

        try confirmFullWrite(for: token, in: fixture)

        XCTAssertEqual(
            manager.observedSizeEvidence(for: token),
            ObservedSizeEvidence(hints: ObservedPackingHints(width: ObservedAxisHint(requested: 1000, observed: 1010)))
        )
        XCTAssertEqual(controller.axManager.lastAppliedFrame(for: token.windowId)?.height, columnHeight)
        _ = try rebuild(fixture)
        XCTAssertTrue(controller.niriLayoutHandler.consumeWindowIntoColumn(containing: handle).didMutate)
        XCTAssertEqual(
            engine.columns(in: fixture.workspaceId).map { Set($0.windowNodes.map(\.token)) },
            [Set(fixture.tokens)]
        )
    }

    func testNarrowerNiriPresetCanRecheckLearnedWidth() throws {
        for centred in [false, true] {
            let fixture = try makeFixture()
            defer { cleanup(fixture) }
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let engine = try XCTUnwrap(controller.niriEngine)
            let token = try XCTUnwrap(fixture.tokens.last)
            let narrow: CGFloat = 559
            let wide: CGFloat = 830
            let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 340))
            engine.presetContainerPrimarySpans = [.fixed(418), .fixed(narrow), .fixed(wide)]
            XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
            XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
            XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)

            if centred {
                controller.niriLayoutHandler.cycleSize(forward: false)
            } else {
                XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))
            }
            let target = try plannedAXTarget(for: token, in: fixture)
            let requested = target.frame
            XCTAssertNotEqual(target.widthPresetGeneration, .none)
            XCTAssertEqual(requested.width, narrow)
            XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
            let retained = try XCTUnwrap(controller.niriLayoutHandler.settledFrames(in: fixture.workspaceId)?[token])
            XCTAssertEqual(retained.width, learned.minSize.width)
            if centred {
                XCTAssertEqual(requested.midX, retained.midX, accuracy: FrameTolerance.frameWrite)
            } else {
                XCTAssertEqual(requested.minX, retained.minX, accuracy: FrameTolerance.frameWrite)
            }
            try confirmWidthRecheck(target, in: fixture)

            XCTAssertEqual(controller.axManager.lastAppliedFrame(for: token.windowId)?.width, narrow)
            XCTAssertEqual(
                manager.observedSizeEvidence(for: token)?.minSize,
                CGSize(width: 1, height: learned.minSize.height)
            )
            let settled = try XCTUnwrap(rebuild(fixture)[token])
            XCTAssertEqual(settled.width, narrow)
            if centred {
                XCTAssertEqual(settled.midX, requested.midX, accuracy: FrameTolerance.frameWrite)
            } else {
                XCTAssertEqual(settled.minX, requested.minX, accuracy: FrameTolerance.frameWrite)
            }
        }
    }

    func testCentredNiriPresetKeepsItsMidpointWhenAnotherWindowArrives() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let engine = try XCTUnwrap(controller.niriEngine)
        let token = try XCTUnwrap(fixture.tokens.last)
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 340))
        let preceding = try XCTUnwrap(manager.handle(for: fixture.tokens[0]))
        let precedingWidth = fixture.monitor.visibleFrame.width - narrow
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(
            .setFixed(precedingWidth),
            target: .window(preceding)
        ))
        engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
        XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
        XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)

        controller.niriLayoutHandler.cycleSize(forward: false)
        let target = try plannedAXTarget(for: token, in: fixture)
        let requested = target.frame
        try confirmWidthRecheck(target, in: fixture)
        let arriving = WindowToken(pid: 709_103, windowId: 709_203)
        _ = WindowAdmissionTestSupport.track(arriving, in: fixture.workspaceId, controller: controller)
        manager.quietArrivalTokens.insert(arriving)

        let plan = try layout(fixture)
        XCTAssertNotNil(engine.findNode(for: arriving, in: fixture.workspaceId))
        XCTAssertEqual(plan.sessionPatch.rememberedFocusToken, token)
        let settled = try XCTUnwrap(plan.diff.frameChanges.first { $0.token == token }).frame
        XCTAssertEqual(settled.width, narrow)
        let window = try XCTUnwrap(engine.findNode(for: token, in: fixture.workspaceId))
        let cycle = try XCTUnwrap(engine.column(of: window)?.centreCycle)
        let span = try XCTUnwrap(cycle.span)
        XCTAssertNil(cycle.widthRecheckMidpoint)
        XCTAssertEqual(span.upperBound - span.lowerBound, settled.width, accuracy: FrameTolerance.frameWrite)
        XCTAssertEqual((span.lowerBound + span.upperBound) / 2, settled.midX, accuracy: FrameTolerance.frameWrite)
        XCTAssertEqual(settled.midX, requested.midX, accuracy: FrameTolerance.frameWrite)
    }

    func testSupersededNiriPresetPreservesLearnedWidthBeforeLayout() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let engine = try XCTUnwrap(controller.niriEngine)
        let token = try XCTUnwrap(fixture.tokens.last)
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 340))
        engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
        XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
        XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)

        XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))
        XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
        XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: true))
        XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
        XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)

        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(narrow)))
        XCTAssertEqual(try rebuild(fixture)[token]?.width, learned.minSize.width)
    }

    func testLateNiriPresetResultKeepsLearnedWidthAfterSupersession() throws {
        for clampsWidth in [false, true] {
            let fixture = try makeFixture()
            defer { cleanup(fixture) }
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let engine = try XCTUnwrap(controller.niriEngine)
            let token = try XCTUnwrap(fixture.tokens.last)
            let original = try XCTUnwrap(fixture.frames[token])
            let wide = original.width
            let narrow = wide / 2
            let learned = ObservedSizeEvidence(
                minSize: CGSize(width: (wide + narrow) / 2, height: original.height)
            )
            let tolerance = FrameTolerance.frameWrite
            engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
            XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
            XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
            XCTAssertEqual(try XCTUnwrap(rebuild(fixture)[token]).width, wide, accuracy: tolerance)

            XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))
            let target = try plannedAXTarget(for: token, in: fixture)
            XCTAssertNotEqual(target.widthPresetGeneration, .none)
            XCTAssertEqual(target.frame.width, narrow, accuracy: tolerance)

            let axManager = controller.axManager
            let ledger = axManager.frameLedger
            var request = try XCTUnwrap(ledger.prepareFrameApplication(
                target, isRetry: false, terminalObserver: nil
            ).request)
            var observed = target.frame
            if clampsWidth {
                observed.size.width += AXRecentFrameWriteFailure.maxAcceptedSizeSnap / 2
                axManager.handleFrameApplyResults([
                    WindowAdmissionTestSupport.verificationMismatchFrameResult(request: request, observed: observed)
                ])
                let retry = try XCTUnwrap(axManager.pendingFrameRetry(for: token.windowId))
                _ = axManager.cancelPendingFrameRetry(for: token.windowId)
                request = try XCTUnwrap(ledger.prepareFrameApplication(
                    retry.applicationTarget(windowId: token.windowId), isRetry: true, terminalObserver: nil
                ).request)
            }

            XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: true))
            XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
            let result = clampsWidth
                ? WindowAdmissionTestSupport.verificationMismatchFrameResult(request: request, observed: observed)
                : WindowAdmissionTestSupport.successfulFrameResult(request: request)
            axManager.handleFrameApplyResults([result])

            XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
            let applied = try XCTUnwrap(axManager.lastAppliedFrame(for: token.windowId))
            XCTAssertEqual(applied.width, observed.width, accuracy: tolerance)
            XCTAssertEqual(try XCTUnwrap(rebuild(fixture)[token]).width, wide, accuracy: tolerance)
        }
    }

    func testPendingNiriPresetRecheckSurvivesOrdinaryLayoutRefresh() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let token = try XCTUnwrap(fixture.tokens.last)
        let engine = try XCTUnwrap(controller.niriEngine)
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 340))
        engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
        XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
        XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)

        XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))
        let target = try plannedAXTarget(for: token, in: fixture)
        XCTAssertEqual(target.frame.width, narrow)
        let axManager = controller.axManager
        let ledger = axManager.frameLedger
        let request = try XCTUnwrap(ledger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: nil
        ).request)
        let refresh = try layout(fixture)
        let executor = LayoutDiffExecutor(refreshController: controller.layoutRefreshController)
        let updates = executor.prepareFrameOnlyUpdates(refresh.diff.frameChanges, controller: controller)
        for update in updates.frameUpdates where update.windowId == token.windowId {
            XCTAssertNil(ledger.prepareFrameApplication(update, isRetry: false, terminalObserver: nil).request)
        }
        axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])

        XCTAssertEqual(axManager.lastAppliedFrame(for: token.windowId)?.width, narrow)
        XCTAssertEqual(manager.observedSizeEvidence(for: token)?.minSize.width, 1)
        XCTAssertEqual(try rebuild(fixture)[token]?.width, narrow)
    }

    func testNiriPresetRecheckWaitsForAFullFrameChange() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let engine = try XCTUnwrap(controller.niriEngine)
        let token = try XCTUnwrap(fixture.tokens.last)
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 340))
        engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
        XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
        var frame = try XCTUnwrap(rebuild(fixture)[token])
        frame.size.width = learned.minSize.width
        XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))

        let monitor = fixture.monitor
        let snapshot = LayoutMonitorSnapshot(
            monitorId: monitor.id, displayId: monitor.displayId, frame: monitor.frame,
            visibleFrame: monitor.visibleFrame, workingFrame: controller.insetWorkingFrame(for: monitor),
            fullscreenLayoutFrame: monitor.frame, scale: 1, orientation: .horizontal
        )
        let context = NiriLayoutDiffContext(
            engine: engine, workspaceId: fixture.workspaceId, canRestoreHiddenWorkspaceWindows: true,
            reassertHidden: true, settledContext: (snapshot, manager.niriViewportState(for: fixture.workspaceId))
        )
        let change = LayoutFrameChange(token: token, frame: frame, forceApply: false)
        var positionOnly = [change.writing(frame, components: .position)]
        controller.niriLayoutHandler.applyWidthPresetRechecks(to: &positionOnly, context: context)
        XCTAssertEqual(positionOnly.first?.components, .position)
        XCTAssertEqual(positionOnly.first?.frame, frame)
        XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)

        let node = try XCTUnwrap(engine.findNode(for: token, in: fixture.workspaceId))
        let generation = try XCTUnwrap(engine.column(of: node)?.widthPresetRecheck?.generation)
        controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
        let driver = manager.animationDriver
        let prior = manager.niriViewportState(for: fixture.workspaceId)
        var moving = prior
        moving.viewOffset += frame.width
        driver.reconcileViewportCommit(
            workspaceId: fixture.workspaceId, previous: prior, next: moving,
            transition: OffsetTransition(kind: .navigationSpring(.niriHorizontalViewMovement)), at: 0
        )
        XCTAssertTrue(controller.niriLayoutHandler.registerScrollAnimation(fixture.workspaceId, on: monitor.displayId))
        let plan = try layout(fixture)
        let pending = try XCTUnwrap(plan.diff.frameChanges.first { $0.token == token })
        XCTAssertEqual(driver.navigationSpring(in: fixture.workspaceId), .forward)
        XCTAssertEqual(pending.frame.size, frame.size)
        XCTAssertEqual(pending.components, .all)
        XCTAssertFalse(pending.isForwardNavigationSample)
        XCTAssertEqual(pending.widthPresetGeneration, .none)
        driver.removeMotions(for: [fixture.workspaceId])
        controller.layoutRefreshController.stopScrollAnimation(for: monitor.displayId)
        let settledPlan = try layout(fixture)
        let settled = try XCTUnwrap(settledPlan.diff.frameChanges.first { $0.token == token })
        XCTAssertTrue(settled.forceApply)
        XCTAssertEqual(settled.frame.width, narrow)
        XCTAssertEqual(settled.widthPresetGeneration, generation)
        let executor = LayoutDiffExecutor(refreshController: controller.layoutRefreshController)
        let target = try XCTUnwrap(
            executor.prepareFrameOnlyUpdates([settled], controller: controller).frameUpdates
                .first
        )
        XCTAssertEqual(target.frame.width, narrow)
        XCTAssertNotEqual(target.widthPresetGeneration, .none)
    }

    func testNiriPresetRechecksSiblingAfterFirstWriteSettles() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let engine = try XCTUnwrap(controller.niriEngine)
        let deferred = fixture.tokens[0]
        let ready = fixture.tokens[1]
        let deferredWindow = try XCTUnwrap(engine.findNode(for: deferred, in: fixture.workspaceId))
        let source = try XCTUnwrap(engine.column(of: deferredWindow))
        let readyWindow = try XCTUnwrap(engine.findNode(for: ready, in: fixture.workspaceId))
        let column = try XCTUnwrap(engine.column(of: readyWindow))
        manager.withEngineMutationScope(in: fixture.workspaceId) {
            engine.moveWindowToColumn(deferredWindow, from: source, to: column, in: fixture.workspaceId)
            source.remove()
        }
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 1))
        engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
        for token in fixture.tokens {
            XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
        }
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
        let previousPlan = try layout(fixture)
        XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))

        let context = NiriLayoutDiffContext(
            engine: engine, workspaceId: fixture.workspaceId, canRestoreHiddenWorkspaceWindows: true,
            reassertHidden: true,
            settledContext: (previousPlan.monitor, manager.niriViewportState(for: fixture.workspaceId))
        )
        var changes = try fixture.tokens.map { token in
            let previous = try XCTUnwrap(previousPlan.diff.frameChanges.first { $0.token == token })
            var frame = previous.frame
            frame.size.width = learned.minSize.width
            return previous.writing(frame, components: token == deferred ? .position : .all)
        }
        controller.niriLayoutHandler.applyWidthPresetRechecks(to: &changes, context: context)
        let executor = LayoutDiffExecutor(refreshController: controller.layoutRefreshController)
        let updates = executor.prepareFrameOnlyUpdates(changes, controller: controller).frameUpdates
        let first = try XCTUnwrap(updates.first { $0.windowId == ready.windowId })
        XCTAssertNotEqual(first.widthPresetGeneration, .none)
        XCTAssertEqual(first.frame.width, narrow)
        XCTAssertEqual(updates.first { $0.windowId == deferred.windowId }?.components, .position)

        let axManager = controller.axManager
        let request = try XCTUnwrap(axManager.frameLedger.prepareFrameApplication(
            first, isRetry: false, terminalObserver: nil
        ).request)
        axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])
        XCTAssertFalse(axManager.isAwaitingWidthRecheck(ready.windowId, generation: first.widthPresetGeneration))
        XCTAssertEqual(manager.observedSizeEvidence(for: deferred), learned)

        let next = try plannedAXTarget(for: deferred, in: fixture)
        XCTAssertNotEqual(next.widthPresetGeneration, .none)
        XCTAssertEqual(next.frame.width, narrow)
    }

    func testRejectedNiriPresetRecheckKeepsLearnedWidth() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let token = try XCTUnwrap(fixture.tokens.last)
        let engine = try XCTUnwrap(controller.niriEngine)
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 340))
        controller.serviceLifecycleManager.connectAXFrameCallbacks(controller)
        engine.presetContainerPrimarySpans = [.fixed(narrow), .fixed(wide)]
        XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
        XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
        let original = try XCTUnwrap(rebuild(fixture)[token])

        XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))
        let target = try plannedAXTarget(for: token, in: fixture)
        XCTAssertEqual(target.frame.width, narrow)
        let axManager = controller.axManager
        let first = try XCTUnwrap(axManager.frameLedger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: nil
        ).request)
        let failure: AXFrameWriteFailureReason = .sizeWriteFailed(.attributeUnsupported)
        axManager.handleFrameApplyResults([WindowAdmissionTestSupport.frameResult(
            request: first, observed: original, failure: failure
        )])
        XCTAssertNil(try rebuild(fixture)[token])
        let scheduledRetry = try XCTUnwrap(axManager.pendingFrameRetry(for: token.windowId))
        _ = axManager.cancelPendingFrameRetry(for: token.windowId)
        let retryTarget = scheduledRetry.applicationTarget(windowId: token.windowId)
        XCTAssertNotEqual(retryTarget.widthPresetGeneration, .none)
        XCTAssertEqual(retryTarget.frame, target.frame)
        let retry = try XCTUnwrap(axManager.frameLedger.prepareFrameApplication(
            retryTarget, isRetry: true, terminalObserver: nil
        ).request)
        axManager.handleFrameApplyResults([WindowAdmissionTestSupport.frameResult(
            request: retry, observed: original, failure: failure
        )])

        XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
        XCTAssertEqual(try rebuild(fixture)[token]?.width, learned.minSize.width)
    }

    func testNiriPresetRelearnsClampedWidthAndStillSkipsDuplicateStops() throws {
        let narrow: CGFloat = 559
        let wide: CGFloat = 830
        let reportedMinimum: CGFloat = 600
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 1))
        for appMinimum: CGFloat in [630, learned.minSize.width] {
            let fixture = try makeFixture()
            defer { cleanup(fixture) }
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let engine = try XCTUnwrap(controller.niriEngine)
            let token = try XCTUnwrap(fixture.tokens.last)
            let handle = try XCTUnwrap(manager.handle(for: token))
            engine.presetContainerPrimarySpans = [.fixed(418), .fixed(narrow), .fixed(wide)]
            manager.setCachedConstraints(
                WindowSizeConstraints(
                    minSize: CGSize(width: reportedMinimum, height: 100),
                    maxSize: .zero,
                    isFixed: false
                ),
                for: token
            )
            XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
            XCTAssertTrue(controller.niriLayoutHandler.setContainerPrimarySpan(.setFixed(wide)))
            XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)

            XCTAssertTrue(controller.niriLayoutHandler.cycleWindowPrimarySpan(forward: false, target: .window(handle)))
            let target = try plannedAXTarget(for: token, in: fixture)
            XCTAssertEqual(target.frame.width, max(narrow, reportedMinimum))
            XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
            let observed = CGRect(
                origin: target.frame.origin, size: CGSize(width: appMinimum, height: target.frame.height)
            )
            try applyStableClamp(of: target, to: observed, in: fixture)

            XCTAssertEqual(manager.observedSizeEvidence(for: token)?.minSize.width, appMinimum)
            XCTAssertEqual(try rebuild(fixture)[token]?.width, appMinimum)
            XCTAssertTrue(controller.niriLayoutHandler.cycleWindowPrimarySpan(forward: false, target: .window(handle)))
            XCTAssertEqual(try rebuild(fixture)[token]?.width, wide)
        }
    }

    func testNiriPresetRecheckRespectsReportedWidthBounds() throws {
        let preset: CGFloat = 630
        let learned = ObservedSizeEvidence(minSize: CGSize(width: 701, height: 1))
        for (minimum, maximum): (CGFloat, CGFloat) in [(550, 600), (610, 600)] {
            let fixture = try makeFixture()
            defer { cleanup(fixture) }
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let engine = try XCTUnwrap(controller.niriEngine)
            let token = try XCTUnwrap(fixture.tokens.last)
            let constraints = WindowSizeConstraints(
                minSize: CGSize(width: minimum, height: 100),
                maxSize: CGSize(width: maximum, height: 0), isFixed: false
            )
            engine.presetContainerPrimarySpans = [.fixed(preset)]
            manager.setCachedConstraints(constraints, for: token)
            XCTAssertTrue(manager.setObservedSizeEvidence(learned, for: token))
            XCTAssertEqual(try rebuild(fixture)[token]?.width, learned.minSize.width)

            XCTAssertTrue(controller.niriLayoutHandler.cycleContainerPrimarySpan(forward: false))
            let target = try plannedAXTarget(for: token, in: fixture)
            XCTAssertEqual(target.frame.width, max(minimum, min(preset, maximum)))
            XCTAssertNotEqual(target.widthPresetGeneration, .none)
            XCTAssertEqual(manager.observedSizeEvidence(for: token), learned)
        }
    }

    func testPositionOnlyUnverifiedAndStaleIdentityWritesDoNotRelax() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let token = try XCTUnwrap(fixture.tokens.last)
        let seeded = ObservedSizeEvidence(minSize: CGSize(width: 1, height: workingHeight))
        XCTAssertTrue(controller.workspaceManager.setObservedSizeEvidence(seeded, for: token))
        let target = try XCTUnwrap(fixture.frames[token])
        let window = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.axRef)
        let stale = AXWindowRef(element: AXUIElementCreateApplication(token.pid + 50), windowId: token.windowId)

        for (label, expectedWindow, components, observed) in [
            ("position-only", window, AXFrameComponents.position, Optional(target)),
            ("unverified", window, AXFrameComponents.all, nil),
            ("stale-identity", stale, AXFrameComponents.all, Optional(target))
        ] {
            let result = AXFrameApplyResult(
                requestId: 1,
                pid: token.pid,
                windowId: token.windowId,
                expectedWindow: expectedWindow,
                targetFrame: target,
                currentFrameHint: nil,
                writeResult: AXFrameWriteResult(
                    observedFrame: observed,
                    writeOrder: .sizeThenPosition,
                    sizeError: .success,
                    positionError: .success,
                    failureReason: nil,
                    components: components
                )
            )
            controller.relaxObservedSizeEvidence(afterVerifiedWrite: result)
            XCTAssertEqual(controller.workspaceManager.observedSizeEvidence(for: token), seeded, label)
        }
    }

    func testEligibleHintRaisesStackedFloorAndIneligibleHintDoesNot() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        XCTAssertEqual(controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
        let hinted = fixture.tokens[1]
        let other = fixture.tokens[0]
        let usable = workingHeight - 3 * 3

        var frames = try rebuild(fixture)
        XCTAssertEqual(try XCTUnwrap(frames[hinted]).height, usable / 2)

        XCTAssertTrue(controller.workspaceManager.setObservedSizeEvidence(
            ObservedSizeEvidence(hints: ObservedPackingHints(height: ObservedAxisHint(requested: 770, observed: 780))),
            for: hinted
        ))
        frames = try rebuild(fixture)
        XCTAssertEqual(try XCTUnwrap(frames[hinted]).height, 780)
        XCTAssertEqual(try XCTUnwrap(frames[other]).height, usable - 780)

        XCTAssertTrue(controller.workspaceManager.setObservedSizeEvidence(
            ObservedSizeEvidence(hints: ObservedPackingHints(height: ObservedAxisHint(requested: 800, observed: 810))),
            for: hinted
        ))
        frames = try rebuild(fixture)
        XCTAssertEqual(try XCTUnwrap(frames[hinted]).height, usable / 2)
        XCTAssertEqual(try XCTUnwrap(frames[other]).height, usable / 2)
    }

    func testDiscardedWidthHintResetsCachedColumnWidth() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        let token = fixture.tokens[1]
        let initialWidth = try XCTUnwrap(fixture.frames[token]).width

        XCTAssertTrue(controller.workspaceManager.setObservedSizeEvidence(
            ObservedSizeEvidence(hints: ObservedPackingHints(width: ObservedAxisHint(
                requested: initialWidth,
                observed: initialWidth + 8
            ))),
            for: token
        ))
        var frames = try rebuild(fixture)
        XCTAssertEqual(try XCTUnwrap(frames[token]).width, initialWidth + 8)

        XCTAssertTrue(controller.workspaceManager.setObservedSizeEvidence(ObservedSizeEvidence(), for: token))
        frames = try rebuild(fixture)
        XCTAssertEqual(try XCTUnwrap(frames[token]).width, initialWidth)
    }

    func testDiagnosticsReportListsObservedSizing() throws {
        let fixture = try makeFixture()
        defer { cleanup(fixture) }
        let controller = fixture.controller
        var report = RuntimeDiagnosticsReport.build(controller, traceLimit: 10)
        XCTAssertTrue(report.contains("== Observed Sizing ==\nnone"))

        XCTAssertTrue(controller.workspaceManager.setObservedSizeEvidence(
            ObservedSizeEvidence(
                minSize: CGSize(width: 520, height: 1),
                hints: ObservedPackingHints(height: ObservedAxisHint(requested: columnHeight, observed: workingHeight))
            ),
            for: fixture.tokens[1]
        ))
        report = RuntimeDiagnosticsReport.build(controller, traceLimit: 10)
        XCTAssertTrue(report.contains("== Observed Sizing ==\nwin=709202 minSize=520.0x1.0 heightHint=1558.0→1564.0"))
    }

    private func learnBoundedHeightGrowth(for token: WindowToken, in fixture: Fixture) throws {
        let target = try XCTUnwrap(fixture.frames[token])
        let window = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token)?.axRef)
        let observed = CGRect(x: target.minX, y: target.minY - 6, width: target.width, height: target.height + 6)
        try applyStableClamp(of: .init(pid: token.pid, window: window, frame: target), to: observed, in: fixture)
        XCTAssertEqual(fixture.controller.axManager.lastAppliedFrame(for: token.windowId), observed)
    }

    private func applyStableClamp(
        of target: AXFrameApplicationTarget,
        to observed: CGRect,
        in fixture: Fixture
    ) throws {
        let controller = fixture.controller
        let axManager = controller.axManager
        let token = WindowToken(pid: target.pid, windowId: target.windowId)
        let priorEvidence = controller.workspaceManager.observedSizeEvidence(for: token)
        let first = try XCTUnwrap(axManager.frameLedger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: nil
        ).request)
        axManager.handleFrameApplyResults([
            WindowAdmissionTestSupport.verificationMismatchFrameResult(request: first, observed: observed)
        ])
        XCTAssertNotNil(axManager.cancelPendingFrameRetry(for: token.windowId))
        XCTAssertEqual(controller.workspaceManager.observedSizeEvidence(for: token), priorEvidence)
        let retry = try XCTUnwrap(axManager.frameLedger.prepareFrameApplication(
            target, isRetry: true, terminalObserver: nil
        ).request)
        axManager.handleFrameApplyResults([
            WindowAdmissionTestSupport.verificationMismatchFrameResult(request: retry, observed: observed)
        ])
    }

    private func confirmFullWrite(for token: WindowToken, in fixture: Fixture, frame: CGRect? = nil) throws {
        let axManager = fixture.controller.axManager
        let window = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token)?.axRef)
        let target = try XCTUnwrap(frame ?? fixture.frames[token])
        axManager.forceApplyNextFrame(for: token.windowId)
        let request = try XCTUnwrap(WindowAdmissionTestSupport.frameRequest(
            axManager.frameLedger, pid: token.pid, window: window, frame: target
        ))
        axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])
    }

    private func confirmWidthRecheck(_ target: AXFrameApplicationTarget, in fixture: Fixture) throws {
        XCTAssertNotEqual(target.widthPresetGeneration, .none)
        let axManager = fixture.controller.axManager
        let request = try XCTUnwrap(axManager.frameLedger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: nil
        ).request)
        axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])
    }

    private func makeFixture() throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMObservedSizePackingHintTests")
        controller.layoutRefreshController.layoutState.isRefreshSuspendedForLockScreen = true
        controller.motionPolicy.animationsEnabled = false
        controller.settings.animationsEnabled = false
        controller.settings.focus.crossesMonitorAtEdge = false
        controller.settings.focus.moveCrossesMonitorAtEdge = false
        controller.settings.gaps.size = 2
        controller.settings.gaps.outerGapLeft = 0
        controller.settings.gaps.outerGapRight = 0
        controller.settings.gaps.outerGapTop = 0
        controller.settings.gaps.outerGapBottom = 0
        controller.settings.borders.enabled = true
        controller.settings.borders.width = 3
        controller.settings.workspaceBar.reserveLayoutSpace = false
        controller.settings.niri.infiniteLoop = false
        controller.settings.workspaces.configurations = [
            WorkspaceConfiguration(name: "1", monitorAssignment: .main, layoutType: .niri),
            WorkspaceConfiguration(name: "6", monitorAssignment: .secondary, layoutType: .niri)
        ]
        controller.workspaceManager.applySettings()
        let primary = Monitor(
            id: .init(displayId: 709_001), displayId: 709_001,
            frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
            visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1084),
            hasNotch: false, name: "Issue709 Primary"
        )
        let secondary = Monitor(
            id: .init(displayId: 709_002), displayId: 709_002,
            frame: CGRect(x: -291, y: 1117, width: 2560, height: 1600),
            visibleFrame: CGRect(x: -291, y: 1117, width: 2560, height: 1570),
            hasNotch: false, name: "Issue709 Secondary"
        )
        let manager = controller.workspaceManager
        controller.settings.monitors.ranking = [primary, secondary].map(OutputId.init(from:))
        manager.applyMonitorConfigurationChange([primary, secondary])
        manager.applySettings()
        manager.setGaps(to: 2)
        let workspaceId = try XCTUnwrap(manager.workspaceId(for: "6", createIfMissing: true))
        manager.assignWorkspaceToMonitor(workspaceId, monitorId: secondary.id)
        XCTAssertTrue(manager.setActiveWorkspace(workspaceId, on: secondary.id))
        _ = manager.setInteractionMonitor(secondary.id)
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        XCTAssertEqual(manager.monitor(for: workspaceId)?.id, secondary.id)
        XCTAssertEqual(controller.activeWorkspace()?.id, workspaceId)
        XCTAssertTrue(secondary.neighborAxes(among: [primary, secondary]).vertical)
        XCTAssertEqual(controller.insetWorkingFrame(for: secondary).height, workingHeight)
        XCTAssertEqual(controller.innerGap(for: secondary), 3)
        let tokens = [WindowToken(pid: 709_101, windowId: 709_201), WindowToken(pid: 709_102, windowId: 709_202)]
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            manager.setCachedConstraints(
                WindowSizeConstraints(minSize: CGSize(width: 100, height: 100), maxSize: .zero, isFixed: false),
                for: token
            )
        }
        controller.serviceLifecycleManager.connectAXFrameCallbacks(controller)
        let initial = Fixture(
            controller: controller,
            workspaceId: workspaceId,
            monitor: secondary,
            tokens: tokens,
            frames: [:]
        )
        let frames = try rebuild(initial)
        let selected = try XCTUnwrap(engine.findNode(for: tokens[1], in: workspaceId))
        manager.withEngineMutationScope(in: workspaceId) { engine.activateWindow(selected.id, in: workspaceId) }
        _ = manager.commitWorkspaceSelection(
            nodeId: selected.id,
            focusedToken: tokens[1],
            in: workspaceId,
            onMonitor: secondary.id
        )
        XCTAssertEqual(try XCTUnwrap(frames[tokens[0]]), CGRect(x: -285, y: 1123, width: 1272.5, height: columnHeight))
        XCTAssertEqual(try XCTUnwrap(frames[tokens[1]]), CGRect(x: 990.5, y: 1123, width: 1272.5, height: columnHeight))
        XCTAssertEqual(engine.columns(in: workspaceId).count, 2)
        return Fixture(
            controller: controller,
            workspaceId: workspaceId,
            monitor: secondary,
            tokens: tokens,
            frames: frames
        )
    }

    private func rebuild(_ fixture: Fixture) throws -> [WindowToken: CGRect] {
        let plan = try layout(fixture)
        return Dictionary(uniqueKeysWithValues: plan.diff.frameChanges.map { ($0.token, $0.frame) })
    }

    private func plannedAXTarget(for token: WindowToken, in fixture: Fixture) throws -> AXFrameApplicationTarget {
        let plan = try layout(fixture)
        let controller = fixture.controller
        let executor = LayoutDiffExecutor(refreshController: controller.layoutRefreshController)
        let change = try XCTUnwrap(plan.diff.frameChanges.first { $0.token == token })
        return try XCTUnwrap(executor.prepareFrameOnlyUpdates([change], controller: controller).frameUpdates.first)
    }

    private func layout(_ fixture: Fixture) throws -> WorkspaceLayoutPlan {
        try XCTUnwrap(fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [fixture.workspaceId]).first
        })
    }

    private func cleanup(_ fixture: Fixture) {
        fixture.controller.layoutRefreshController.resetState()
        fixture.controller.axManager.cleanup()
        fixture.controller.surfaceReconciler.cleanup()
    }
}

final class NiriPackingHintSpanTests: XCTestCase {
    private func column(withHints hints: ObservedPackingHints) -> NiriContainer {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let window = engine.addWindow(token: WindowToken(pid: 1, windowId: 1), to: workspaceId, afterSelection: nil)
        window.packingHints = hints
        return engine.columns(in: workspaceId)[0]
    }

    func testEligibleWidthHintRaisesColumnWidthWithinLimit() {
        let column = column(withHints: ObservedPackingHints(width: ObservedAxisHint(requested: 795, observed: 801)))
        XCTAssertEqual(column.resolvedWidthPixels(.proportion(0.5), availableSpan: 1600, gaps: 3, contentInset: 0), 801)
        XCTAssertEqual(column.resolvedWidthPixels(.fixed(700), availableSpan: 1600, gaps: 3, contentInset: 0), 700)
        XCTAssertEqual(column.resolvedWidthPixels(.fixed(796), availableSpan: 802, gaps: 3, contentInset: 0), 796)
    }

    func testHintChangeKeepsInFlightWidthAnimationTarget() {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 1, windowId: 1)
        _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        let column = engine.columns(in: workspaceId)[0]
        column.cachedWidth = 960
        column.cachedHeight = 500
        column.targetWidth = 800

        engine.updateWindowConstraints(
            for: token,
            constraints: .unconstrained,
            packingHints: ObservedPackingHints(width: ObservedAxisHint(requested: 1000, observed: 1006)),
            in: workspaceId,
            motion: .disabled
        )

        XCTAssertEqual(column.cachedWidth, 960)
        XCTAssertEqual(column.targetWidth, 800)
        XCTAssertEqual(column.cachedHeight, 0)

        column.targetWidth = nil
        engine.updateWindowConstraints(
            for: token,
            constraints: .unconstrained,
            packingHints: .none,
            in: workspaceId,
            motion: .disabled
        )

        XCTAssertEqual(column.cachedWidth, 0)
    }

    func testEligibleHeightHintRaisesColumnHeightForVerticalOrientation() {
        let column = column(withHints: ObservedPackingHints(height: ObservedAxisHint(requested: 795, observed: 801)))
        XCTAssertEqual(
            column.resolvedHeightPixels(.proportion(0.5), availableSpan: 1600, gaps: 3, contentInset: 0),
            801
        )
        XCTAssertEqual(column.resolvedHeightPixels(.fixed(700), availableSpan: 1600, gaps: 3, contentInset: 0), 700)
        XCTAssertEqual(
            column.resolvedWidthPixels(.proportion(0.5), availableSpan: 1600, gaps: 3, contentInset: 0),
            795.5
        )
    }
}
