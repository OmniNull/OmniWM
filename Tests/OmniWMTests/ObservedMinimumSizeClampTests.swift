// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ObservedMinimumSizeClampTests: XCTestCase {
    func testStableClampGrowsOnlyRefusedAxesAndDoesNotInvalidateDuplicates() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        XCTAssertTrue(manager.setObservedSizeEvidence(
            ObservedSizeEvidence(minSize: CGSize(width: 500, height: 620)),
            for: fixture.token
        ))
        var invalidatedWorkspaces: [WorkspaceDescriptor.ID?] = []
        manager.onRuntimeInvalidation = { workspaceId, domains, _ in
            if domains.contains(.layout) {
                invalidatedWorkspaces.append(workspaceId)
            }
        }
        let target = CGRect(x: 20, y: 30, width: 400, height: 300)
        let result = clampResult(
            fixture,
            target: target,
            observed: CGRect(x: 20, y: 30, width: 520, height: 300)
        )

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(result)

        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token)?.minSize, CGSize(width: 520, height: 620))
        XCTAssertEqual(invalidatedWorkspaces, [fixture.workspaceId])
        let adoptedSeq = manager.worldSeq

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(result)
        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: target, observed: CGRect(x: 20, y: 30, width: 510, height: 300))
        )

        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token)?.minSize, CGSize(width: 520, height: 620))
        XCTAssertEqual(invalidatedWorkspaces, [fixture.workspaceId])
        XCTAssertEqual(manager.worldSeq, adoptedSeq)

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: target, observed: CGRect(x: 20, y: target.maxY - 700, width: 400, height: 700))
        )

        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token)?.minSize, CGSize(width: 520, height: 700))
        XCTAssertEqual(invalidatedWorkspaces, [fixture.workspaceId, fixture.workspaceId])
    }

    func testStableClampClassifiesEachAxisByConvergenceBound() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let target = CGRect(x: 20, y: 30, width: 400, height: 300)

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: target, observed: CGRect(x: 20, y: 24, width: 520, height: 306))
        )

        XCTAssertEqual(
            manager.observedSizeEvidence(for: fixture.token),
            ObservedSizeEvidence(
                minSize: CGSize(width: 520, height: 1),
                hints: ObservedPackingHints(height: ObservedAxisHint(requested: 300, observed: 306))
            )
        )

        let taller = CGRect(x: 20, y: 30, width: 400, height: 400)
        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: taller, observed: CGRect(x: 20, y: 24, width: 400, height: 406))
        )
        let replacedSeq = manager.worldSeq

        XCTAssertEqual(
            manager.observedSizeEvidence(for: fixture.token),
            ObservedSizeEvidence(
                minSize: CGSize(width: 520, height: 1),
                hints: ObservedPackingHints(height: ObservedAxisHint(requested: 400, observed: 406))
            )
        )

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: taller, observed: CGRect(x: 20, y: 24, width: 400, height: 406))
        )
        XCTAssertEqual(manager.worldSeq, replacedSeq)
    }

    func testStableClampRejectsWrongProcessAndReplacedAXIdentity() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let target = CGRect(x: 20, y: 30, width: 400, height: 300)
        let observed = CGRect(x: 20, y: 30, width: 520, height: 300)
        let originalResult = clampResult(fixture, target: target, observed: observed)

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: target, observed: observed, pid: fixture.token.pid + 1)
        )
        XCTAssertNil(manager.observedSizeEvidence(for: fixture.token)?.minSize)

        XCTAssertNotNil(manager.removeWindow(pid: fixture.token.pid, windowId: fixture.token.windowId))
        let replacement = AXWindowRef(
            element: AXUIElementCreateApplication(fixture.token.pid + 1),
            windowId: fixture.token.windowId
        )
        let replacementToken = manager.addWindow(
            replacement,
            pid: fixture.token.pid,
            windowId: fixture.token.windowId,
            to: fixture.workspaceId
        )
        XCTAssertFalse(sameAXWindowIdentity(fixture.window, replacement))

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(originalResult)

        XCTAssertNil(manager.observedSizeEvidence(for: replacementToken)?.minSize)
        let replacementReference = try XCTUnwrap(manager.entry(for: replacementToken)?.axRef)
        XCTAssertTrue(sameAXWindowIdentity(replacementReference, replacement))

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
            clampResult(fixture, target: target, observed: observed, window: replacement)
        )
        XCTAssertEqual(manager.observedSizeEvidence(for: replacementToken)?.minSize, CGSize(width: 520, height: 1))
    }

    func testStableClampDoesNotLearnFromFloatingFullscreenOrHiddenWindows() throws {
        for state in ["floating", "fullscreen", "parked", "app-hidden"] {
            let fixture = try makeFixture()
            let manager = fixture.controller.workspaceManager
            switch state {
            case "floating":
                XCTAssertTrue(manager.setWindowMode(.floating, for: fixture.token))
            case "fullscreen":
                manager.setLayoutReason(.nativeFullscreen, for: fixture.token)
            case "parked":
                manager.setHiddenState(
                    HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .layoutTransient(.left)),
                    for: fixture.token
                )
            default:
                manager.setAppHidden(true, pid: fixture.token.pid, source: .service)
            }
            let initialSeq = manager.worldSeq

            fixture.controller.adoptObservedMinimumAfterStableSizeClamp(
                clampResult(
                    fixture,
                    target: CGRect(x: 20, y: 30, width: 400, height: 300),
                    observed: CGRect(x: 20, y: 30, width: 520, height: 300)
                )
            )

            XCTAssertNil(manager.observedSizeEvidence(for: fixture.token)?.minSize, state)
            XCTAssertEqual(manager.worldSeq, initialSeq, state)
        }
    }

    private func fullscreenRestoreFrames(on screen: CGRect) -> (desktop: CGRect, target: CGRect) {
        let menuBarHeight: CGFloat = 30
        let desktop = screen.divided(atDistance: menuBarHeight, from: .maxYEdge).remainder
        let sideAndBottomGap: CGFloat = 8
        let topGap: CGFloat = 12
        let target = CGRect(
            x: desktop.minX + sideAndBottomGap,
            y: desktop.minY + sideAndBottomGap,
            width: desktop.width - 2 * sideAndBottomGap,
            height: desktop.height - sideAndBottomGap - topGap
        )
        return (desktop, target)
    }

    func testTerminalSizeRefusalIgnoresNativeFullscreenGeometryDuringRestore() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let screen = CGRect(x: -2_560, y: 150, width: 2_560, height: 1_440)
        let (desktop, target) = fullscreenRestoreFrames(on: screen)
        let monitor = Monitor(
            id: .init(displayId: 467_602),
            displayId: 467_602,
            frame: screen,
            visibleFrame: desktop,
            hasNotch: false,
            name: "Native fullscreen"
        )
        manager.applyMonitorConfigurationChange([monitor])
        let existing = ObservedSizeEvidence(minSize: CGSize(width: 500, height: 400))
        XCTAssertTrue(manager.setObservedSizeEvidence(existing, for: fixture.token))
        func refuse(_ observed: CGRect) {
            fixture.controller.axEventHandler.handleTerminalFrameRefusal(AXFrameTerminalRefusal(
                pid: fixture.token.pid,
                windowId: fixture.token.windowId,
                targetFrame: target,
                observedFrame: observed,
                failureReason: .sizeWriteFailed(.cannotComplete)
            ))
        }

        manager.setLayoutReason(.nativeFullscreen, for: fixture.token)
        refuse(desktop)
        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token), existing)

        manager.setLayoutReason(.standard, for: fixture.token)
        refuse(screen)
        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token), existing)

        refuse(desktop)
        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token)?.minSize, desktop.size)
    }

    func testNativeFullscreenRestoreCanRetryOnceAfterTwoRefusedSizeWrites() throws {
        for acceptsRestore in [true, false] {
            let fixture = try makeFixture()
            let refresh = fixture.controller.layoutRefreshController
            let axManager = fixture.controller.axManager
            let ledger = axManager.frameLedger
            let screen = CGRect(x: 0, y: 0, width: 2_560, height: 1_440)
            let target = fullscreenRestoreFrames(on: screen).target
            refresh.markNativeFullscreenRestoredForFrameApply(fixture.token)
            let update = try XCTUnwrap(refresh.diffExecutor.prepareFrameOnlyUpdates(
                [LayoutFrameChange(token: fixture.token, frame: target, forceApply: false)],
                controller: fixture.controller
            ).frameUpdates.first)
            func refuse(_ request: AXFrameApplicationRequest) -> AXFrameApplyOutcome {
                ledger.handleFrameApplyResults([WindowAdmissionTestSupport.frameResult(
                    request: request, observed: screen, failure: .sizeWriteFailed(.cannotComplete),
                    sizeError: .cannotComplete
                )])
            }

            var request = try XCTUnwrap(ledger.prepareFrameApplication(
                update, isRetry: false, terminalObserver: nil
            ).request)
            var completions: [AXFrameApplyResult] = []
            for delayed in [false, true] {
                let outcome = refuse(request)
                XCTAssertTrue(outcome.terminalRefusals.isEmpty)
                let retry = try XCTUnwrap(outcome.retries.first)
                XCTAssertEqual(retry.delay > .zero, delayed)
                let retryTarget = retry.applicationTarget(windowId: update.windowId)
                axManager.scheduleFrameRetry(retry)
                axManager.applyFramesParallel([retryTarget])
                axManager.applyFramesParallel([retryTarget], terminalObserver: { completions.append($0) })
                XCTAssertEqual(axManager.pendingFrameRetry(for: update.windowId), retry)
                _ = axManager.cancelPendingFrameRetry(for: update.windowId)
                XCTAssertTrue(completions.isEmpty)
                request = try XCTUnwrap(ledger.prepareFrameApplication(
                    retryTarget, isRetry: true, terminalObserver: nil
                ).request)
                XCTAssertEqual(request.frame, target)
            }

            let outcome: AXFrameApplyOutcome
            if acceptsRestore {
                outcome = ledger
                    .handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])
                XCTAssertEqual(ledger.lastAppliedFrame(for: update.windowId), target)
            } else {
                outcome = refuse(request)
                XCTAssertTrue(outcome.retries.isEmpty)
                XCTAssertEqual(outcome.terminalRefusals.count, 1)
                XCTAssertNil(ledger.prepareFrameApplication(update, isRetry: false, terminalObserver: nil).request)
            }
            for delivery in outcome.deliveries { delivery.deliver() }
            XCTAssertEqual(completions.map(\.requestId), [request.requestId, request.requestId])
        }
    }

    func testDelayedRestoreRetryYieldsToChangedTargetOrAXIdentity() throws {
        let fixture = try makeFixture()
        let token = fixture.token
        let screen = CGRect(x: 0, y: 0, width: 2_560, height: 1_440)
        let frame = fullscreenRestoreFrames(on: screen).target
        var budget = AXFrameRetryBudget(immediate: false, afterNativeFullscreen: true)
        let delay = try XCTUnwrap(budget.nextDelay(for: .sizeWriteFailed(.cannotComplete)))
        XCTAssertGreaterThan(delay, .zero)
        let retry = AXFrameRetryRequest(
            requestId: 7, pid: token.pid, windowId: token.windowId, expectedWindow: fixture.window,
            frame: frame, currentFrameHint: nil, delay: delay
        )
        let replacement = AXWindowRef(
            element: AXUIElementCreateApplication(token.pid + 1), windowId: token.windowId
        )
        for target in [
            AXFrameApplicationTarget(
                pid: token.pid,
                window: fixture.window,
                frame: frame.insetBy(dx: frame.minX, dy: 0)
            ),
            AXFrameApplicationTarget(pid: token.pid, window: replacement, frame: frame)
        ] {
            let decision = AXFrameApplicationLedger().prepareFrameApplication(
                target, isRetry: false, terminalObserver: nil, pendingRetry: retry
            )
            XCTAssertTrue(decision.shouldCancelPendingRetry)
            XCTAssertNotNil(decision.request)
        }
    }

    func testObservedMinimumSurvivesFrameInvalidationAndRepacksThreeColumns() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let monitor = Monitor(
            id: .init(displayId: 467_601),
            displayId: 467_601,
            frame: CGRect(x: 0, y: 0, width: 1_920, height: 1_080),
            visibleFrame: CGRect(x: 0, y: 0, width: 1_920, height: 1_080),
            hasNotch: false,
            name: "Clamp packing"
        )
        manager.applyMonitorConfigurationChange([monitor])
        controller.settings.animationsEnabled = false
        controller.motionPolicy.animationsEnabled = false
        controller.settings.gaps.size = 12
        manager.setGaps(to: 12)
        controller.settings.gaps.outerGapLeft = 0
        controller.settings.gaps.outerGapRight = 0
        controller.settings.gaps.outerGapTop = 0
        controller.settings.gaps.outerGapBottom = 0
        controller.settings.niri.defaultContainerPrimarySpan = 1.0 / 3.0
        controller.settings.niri.visibleContainerCount = 3
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        engine.defaultContainerPrimarySpan = 1.0 / 3.0
        engine.visibleContainerCount = 3
        var tokens = [fixture.token]
        for index in 1 ... 2 {
            let token = WindowToken(pid: fixture.token.pid + pid_t(index), windowId: fixture.token.windowId + index)
            _ = WindowAdmissionTestSupport.track(token, in: fixture.workspaceId, controller: controller)
            tokens.append(token)
        }
        for token in tokens {
            manager.setCachedConstraints(.unconstrained, for: token)
        }
        let initialPlan = try XCTUnwrap(manager.withEngineMutationScope {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [fixture.workspaceId]).first
        })
        let target = try XCTUnwrap(initialPlan.diff.frameChanges.first { $0.token == fixture.token }?.frame)
        let accepted = CGRect(origin: target.origin, size: CGSize(width: target.width + 120, height: target.height))

        controller.adoptObservedMinimumAfterStableSizeClamp(clampResult(fixture, target: target, observed: accepted))
        controller.axManager.confirmFrameWrite(for: fixture.token.windowId, frame: accepted)
        controller.axManager.invalidateAppliedFrame(for: fixture.token.windowId)

        XCTAssertNil(controller.axManager.lastAppliedFrame(for: fixture.token.windowId))
        XCTAssertEqual(
            manager.observedSizeEvidence(for: fixture.token)?.minSize,
            CGSize(width: accepted.width, height: 1)
        )
        let plan = try XCTUnwrap(manager.withEngineMutationScope {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [fixture.workspaceId]).first
        })
        let frames = Dictionary(uniqueKeysWithValues: plan.diff.frameChanges.map { ($0.token, $0.frame) })
        XCTAssertEqual(frames.count, 3)
        let first = try XCTUnwrap(frames[fixture.token])
        XCTAssertEqual(first.width, accepted.width)
        let orderedFrames = frames.values.sorted { $0.minX < $1.minX }
        XCTAssertGreaterThan(
            try XCTUnwrap(orderedFrames.last).maxX - XCTUnwrap(orderedFrames.first).minX,
            monitor.visibleFrame.width
        )
        for index in 1 ..< orderedFrames.count {
            XCTAssertEqual(orderedFrames[index].minX - orderedFrames[index - 1].maxX, 12)
        }
        XCTAssertEqual(
            try XCTUnwrap(engine.findNode(for: fixture.token, in: fixture.workspaceId)).constraints.minSize.width,
            accepted.width
        )

        controller.axManager.confirmFrameWrite(for: fixture.token.windowId, frame: first)

        XCTAssertEqual(
            controller.axManager.animationFrameComponents(
                for: fixture.token.windowId,
                targetFrame: first.offsetBy(dx: -100, dy: 0)
            ),
            .position
        )
    }

    func testAMinimumIsLearnedWhileTheWindowsHeightAnimates() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        fixture.controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let node = engine.findNode(for: fixture.token, in: fixture.workspaceId)
            ?? engine.addWindow(token: fixture.token, to: fixture.workspaceId, afterSelection: nil)
        node.animateHeightFrom(
            delta: 400,
            clock: engine.animationClock,
            config: engine.windowMovementAnimationConfig,
            displayRefreshRate: 60,
            animated: true
        )
        XCTAssertNotNil(node.heightAnimation)
        let target = CGRect(x: 20, y: 30, width: 400, height: 300)
        let taller = CGRect(x: 20, y: target.maxY - 700, width: 400, height: 700)

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(clampResult(
            fixture,
            target: target,
            observed: taller
        ))

        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token)?.minSize.height, taller.height)
    }

    func testAMinimumIsLearnedWhileTheColumnsWidthAnimates() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        fixture.controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let node = engine.findNode(for: fixture.token, in: fixture.workspaceId)
            ?? engine.addWindow(token: fixture.token, to: fixture.workspaceId, afterSelection: nil)
        let column = try XCTUnwrap(node.parent as? NiriContainer)
        column.animateWidthTo(
            newWidth: 300,
            clock: engine.animationClock,
            config: engine.windowMovementAnimationConfig,
            animated: true
        )
        XCTAssertTrue(column.hasWidthAnimationRunning)
        let target = CGRect(x: 20, y: 30, width: 300, height: 400)
        let wider = CGRect(x: 20, y: 30, width: 520, height: 400)

        fixture.controller.adoptObservedMinimumAfterStableSizeClamp(clampResult(
            fixture,
            target: target,
            observed: wider
        ))

        XCTAssertEqual(manager.observedSizeEvidence(for: fixture.token)?.minSize.width, wider.width)
    }

    private struct Fixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let token: WindowToken
        let window: AXWindowRef
    }

    private func makeFixture() throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMObservedMinimumSizeClampTests")
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = WindowToken(pid: 467_591, windowId: 467_691)
        let window = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        return Fixture(controller: controller, workspaceId: workspaceId, token: token, window: window)
    }

    private func clampResult(
        _ fixture: Fixture,
        target: CGRect,
        observed: CGRect,
        pid: pid_t? = nil,
        window: AXWindowRef? = nil
    ) -> AXFrameApplyResult {
        AXFrameApplyResult(
            requestId: 1,
            pid: pid ?? fixture.token.pid,
            windowId: fixture.token.windowId,
            expectedWindow: window ?? fixture.window,
            targetFrame: target,
            currentFrameHint: nil,
            writeResult: AXFrameWriteResult(
                observedFrame: observed,
                writeOrder: .sizeThenPosition,
                sizeError: .success,
                positionError: .success,
                failureReason: .verificationMismatch
            )
        )
    }
}

extension ObservedMinimumSizeClampTests {
    private func makeDwindleWorkspace(in controller: WMController) throws -> WorkspaceDescriptor.ID {
        let screen = CGRect(x: 0, y: 0, width: 2_560, height: 1_440)
        controller.workspaceManager.applyMonitorConfigurationChange([Monitor(
            id: .init(displayId: 467_605),
            displayId: 467_605,
            frame: screen,
            visibleFrame: screen,
            hasNotch: false,
            name: "Dwindle"
        )])
        let workspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "625", layoutType: .dwindle, controller: controller
        ))
        _ = controller.workspaceManager.focusWorkspace(named: "625")
        return workspaceId
    }

    func testDwindleRechecksOnlyTheLaunchSizeAxisAfterAdmission() async throws {
        let controller = WindowAdmissionTestSupport.controller()
        let manager = controller.workspaceManager
        let workspaceId = try makeDwindleWorkspace(in: controller)
        let monitor = try XCTUnwrap(manager.monitor(for: workspaceId))
        let token = WindowToken(pid: 467_606, windowId: 467_607)
        let launch = CGRect(x: 0, y: 12, width: 2_560, height: 1_392)
        func admit(_ token: WindowToken) {
            controller.axEventHandler.trackPreparedCreate(.init(
                windowId: UInt32(token.windowId), token: token, axRef: WindowAdmissionTestSupport.axRef(for: token),
                ruleEffects: .none, admissionHints: .none, appFullscreen: false,
                replacementMetadata: .init(workspaceId: workspaceId, mode: .tiling, frame: launch),
                structuralReplacementMatch: nil, observedFrame: launch
            ))
        }

        let reused = WindowToken(pid: token.pid, windowId: 467_608)
        admit(reused)
        XCTAssertNotNil(manager.removeWindow(pid: reused.pid, windowId: reused.windowId))
        _ = WindowAdmissionTestSupport.track(reused, in: workspaceId, controller: controller)
        let realMinimum = ObservedSizeEvidence(minSize: launch.size)
        XCTAssertTrue(manager.setObservedSizeEvidence(realMinimum, for: reused))

        let rebound = WindowToken(pid: token.pid, windowId: 467_609)
        admit(rebound)
        let original = try XCTUnwrap(manager.entry(for: rebound))
        let replacement = AXWindowRef(
            element: AXUIElementCreateApplication(rebound.pid + 1), windowId: rebound.windowId
        )
        let updated = try XCTUnwrap(manager.rekeyWindow(from: rebound, to: rebound, newAXRef: replacement))
        XCTAssertEqual(updated.admission, original.admission)
        XCTAssertFalse(sameAXWindowIdentity(try XCTUnwrap(original.axRef), try XCTUnwrap(updated.axRef)))
        XCTAssertTrue(manager.setObservedSizeEvidence(realMinimum, for: rebound))

        admit(token)
        let window = try XCTUnwrap(manager.entry(for: token)?.axRef)
        let fixture = Fixture(controller: controller, workspaceId: workspaceId, token: token, window: window)
        let target = CGRect(x: 1_300, y: 8, width: 1_252, height: 1_392)
        manager.setCachedConstraints(
            WindowSizeConstraints(minSize: CGSize(width: 150, height: 130), maxSize: .zero, isFixed: false),
            for: token
        )
        let observed = CGRect(origin: target.origin, size: launch.size)
        let refusal = clampResult(fixture, target: target, observed: observed)
        XCTAssertTrue(manager.setObservedSizeEvidence(
            ObservedSizeEvidence(minSize: CGSize(width: 1, height: 320)), for: token
        ))
        controller.adoptObservedMinimumAfterStableSizeClamp(refusal)
        XCTAssertEqual(manager.observedSizeEvidence(for: token)?.minSize.width, launch.width)

        let deadline = ContinuousClock.now + .seconds(4)
        while manager.observedSizeEvidence(for: token)?.minSize.width == launch.width,
              ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(manager.observedSizeEvidence(for: reused), realMinimum)
        XCTAssertEqual(manager.observedSizeEvidence(for: rebound), realMinimum)
        XCTAssertEqual(
            controller.layoutRefreshController.destinationConstraints(for: token, on: monitor).minSize,
            CGSize(width: 150, height: 320)
        )
        controller.adoptObservedMinimumAfterStableSizeClamp(refusal)
        XCTAssertEqual(manager.observedSizeEvidence(for: token)?.minSize.width, launch.width)
    }
}
