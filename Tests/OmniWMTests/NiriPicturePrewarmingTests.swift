// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class NiriPicturePrewarmingTests: XCTestCase {
    private let workspaceId = WorkspaceDescriptor.ID()
    private let token = WindowToken(pid: 123, windowId: 456)
    private let display = CGRect(x: 0, y: 0, width: 1200, height: 800)

    @MainActor
    private final class CaptureLog {
        var eligible = true
        var tokens: [WindowToken] = []
        var completions: [@MainActor (CGImage?) -> Void] = []

        func capture(_ token: WindowToken, completion: @escaping @MainActor (CGImage?) -> Void) -> Task<Void, Never>? {
            tokens.append(token)
            completions.append(completion)
            return Task {}
        }
    }

    private final class Surface: NiriEdgePictureSurface {
        let isVisibleForCapture = true
        var image: CGImage?
        var geometry: NiriEdgePictureGeometry?
        var destroyed = false
        var hidden = false

        func update(
            geometry: NiriEdgePictureGeometry,
            content: NiriPictureContent,
            activate _: @escaping @MainActor () -> Void
        ) {
            self.geometry = geometry
            self.image = content.image
        }

        func setOrderingTarget(_: Int?) {}
        func hide() {
            hidden = true
        }

        func destroy() {
            destroyed = true
        }
    }

    func testSettledPrewarmRunsBeforeEmptyPictureEarlyReturnAndDoesNotRetryFailure() {
        let log = CaptureLog()
        let presenter = presenter(log)
        let settled = plan(warm: [token: display.size])
        presenter.reconcile(settled)
        XCTAssertEqual(log.tokens, [token])
        log.completions[0](nil)
        presenter.reconcile(settled)
        XCTAssertEqual(log.tokens, [token])
        XCTAssertTrue(presenter.readyTokens.isEmpty)
    }

    func testStillReadinessRequiresItsOwnDisplayAndScale() throws {
        let log = CaptureLog()
        let presenter = presenter(log)
        let settled = plan(warm: [token: display.size])
        presenter.reconcile(settled)

        XCTAssertFalse(presenter.hasReadyStill(token, in: workspaceId, on: settled.monitor))
        try XCTUnwrap(log.completions.first)(image())

        XCTAssertTrue(presenter.hasReadyStill(token, in: workspaceId, on: settled.monitor))
        let differentScale = plan(scale: settled.monitor.scale * 2)
        XCTAssertFalse(presenter.hasReadyStill(token, in: workspaceId, on: differentScale.monitor))
        presenter.reconcile(settled)
        XCTAssertEqual(log.tokens, [token])
    }

    func testSettledPrewarmUsesAVerifiedSizeWithoutWaitingForAFrameCallback() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMNiriPicturePrewarmingTests")
        let ledger = controller.axManager.frameLedger
        let window = WindowAdmissionTestSupport.axRef(for: token)
        let request = try XCTUnwrap(WindowAdmissionTestSupport.frameRequest(
            ledger, pid: token.pid, window: window, frame: display
        ))
        _ = ledger.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])
        XCTAssertEqual(ledger.trustedVerifiedSize(for: token.windowId), display.size)

        let log = CaptureLog()
        let presenter = presenter(log)
        var settled = plan(warm: [token: display.size])
        settled.diff.frameChanges = [.init(token: token, frame: display, forceApply: false)]

        presenter.reconcile(settled, checkingSizesWith: controller.axManager)

        XCTAssertEqual(log.tokens, [token])
        XCTAssertNil(presenter.pendingCaptures[token])
    }

    func testParkedPortraitCanRecoverWhenItsSpeculativeStillFailed() throws {
        let log = CaptureLog()
        let surface = Surface()
        var retry: (@MainActor () -> Void)?
        let presenter = NiriEdgePictures(
            capture: log.capture,
            scheduleStillRetry: { _, action in
                retry = action
                return Task {}
            },
            makeSurface: { surface }, activate: { _, _ in }
        )
        let warm = [token: display.size]
        presenter.reconcile(plan(warm: warm))
        try XCTUnwrap(log.completions.first)(nil)
        XCTAssertNil(retry)

        presenter.reconcile(plan(warm: warm, pictured: true))
        try XCTUnwrap(retry)()
        let still = try image()
        try XCTUnwrap(log.completions.dropFirst().first)(still)
        XCTAssertTrue(surface.image === still)
        XCTAssertNil(presenter.pictures[token]?.captureRetry)
    }

    func testPrewarmedImageMountsImmediatelyAndOneMotionRefreshReplacesIt() throws {
        let log = CaptureLog()
        let surface = Surface()
        let presenter = presenter(log, surface: surface)
        let first = try image()
        let newer = try image()
        presenter.reconcile(plan(warm: [token: display.size]))
        log.completions[0](first)
        XCTAssertEqual(presenter.readyTokens, [token])
        let moving = plan(settled: false, motion: [token: display.size], pictured: true)
        presenter.reconcile(moving)
        XCTAssertTrue(surface.image === first)
        XCTAssertEqual(log.tokens, [token, token])
        presenter.reconcile(moving)
        XCTAssertEqual(log.tokens, [token, token])
        log.completions[1](newer)
        XCTAssertTrue(surface.image === newer)
        XCTAssertEqual(surface.geometry?.frame, pictureFrame)
        XCTAssertFalse(surface.destroyed)
    }

    func testMotionSizeRefreshKeepsUsableWarmImageAndReadiness() throws {
        let log = CaptureLog()
        let surface = Surface()
        let presenter = presenter(log, surface: surface)
        let warm = try image()
        presenter.reconcile(plan(warm: [token: display.size]))
        log.completions[0](warm)
        let changedSize = CGSize(width: display.width, height: display.height / 2)
        presenter.reconcile(plan(settled: false, motion: [token: changedSize], pictured: true))
        XCTAssertEqual(log.tokens, [token, token])
        XCTAssertEqual(presenter.readyTokens, [token])
        XCTAssertTrue(surface.image === warm)
        log.completions[1](nil)
        XCTAssertEqual(presenter.readyTokens, [token])
        XCTAssertTrue(surface.image === warm)
    }

    func testPendingLandingCaptureIsInvalidatedWithItsContext() {
        let log = CaptureLog()
        let presenter = presenter(log)
        var landing = plan(warm: [token: display.size])
        landing.diff.frameChanges = [LayoutFrameChange(token: token, frame: display, forceApply: false)]
        presenter.reconcile(landing)
        presenter.retainCurrentContexts { _, _, _, _ in false }
        presenter.frameApplicationEnded(token: token, targetFrame: display)
        XCTAssertTrue(log.tokens.isEmpty)
    }

    func testRetargetAdmitsOnlyNewMotionCandidate() {
        let log = CaptureLog()
        let presenter = presenter(log)
        let other = WindowToken(pid: token.pid, windowId: token.windowId + 1)
        presenter.reconcile(plan(settled: false, motion: [token: display.size]))
        presenter.reconcile(plan(settled: false, motion: [token: display.size]))
        presenter.reconcile(plan(settled: false, motion: [token: display.size, other: display.size]))
        XCTAssertEqual(log.tokens, [token, other])
    }

    func testChangedSettledKeyCapturesButInteractiveResizeDoesNot() {
        let log = CaptureLog()
        let presenter = presenter(log)
        presenter.reconcile(plan(warm: [token: display.size]))
        log.completions[0](nil)
        let resized = CGSize(width: display.width, height: display.height / 2)
        var dragging = plan(warm: [token: resized])
        dragging.isInteractiveResize = true
        presenter.reconcile(dragging)
        XCTAssertEqual(log.tokens, [token])
        presenter.reconcile(plan(warm: [token: resized]))
        XCTAssertEqual(log.tokens, [token, token])
    }

    func testResizedLandingCapturesOnlyAfterMatchingAppliedFrame() {
        let log = CaptureLog()
        let presenter = presenter(log)
        var landing = plan(warm: [token: display.size])
        landing.diff.frameChanges = [LayoutFrameChange(token: token, frame: display, forceApply: false)]
        presenter.reconcile(landing)
        XCTAssertTrue(log.tokens.isEmpty)
        presenter.frameApplicationEnded(token: token, targetFrame: pictureFrame)
        XCTAssertTrue(log.tokens.isEmpty)
        presenter.frameApplicationEnded(token: token, targetFrame: display)
        XCTAssertEqual(log.tokens, [token])
    }

    func testFractionalLandingWaitsForTheSubmittedFrameEvenAfterRetargeting() {
        let log = CaptureLog()
        let presenter = presenter(log)
        let frame = display.insetBy(dx: 0, dy: 1.5)
        var change = LayoutFrameChange(token: token, frame: frame, forceApply: false)
        change.settledColumnAxis = .vertical
        var landing = plan(warm: [token: frame.size], scale: 2)
        landing.diff.frameChanges = [change]
        presenter.reconcile(landing)
        XCTAssertEqual(presenter.pendingCaptures[token]?.targetFrame, change.applicationFrame)

        var moved = LayoutFrameChange(token: token, frame: frame.offsetBy(dx: 0, dy: -1), forceApply: false)
        moved.settledColumnAxis = .vertical
        presenter.updatePendingCapture(for: moved, in: workspaceId)
        presenter.frameApplicationEnded(token: token, targetFrame: change.applicationFrame)
        XCTAssertTrue(log.tokens.isEmpty)
        presenter.frameApplicationEnded(token: token, targetFrame: moved.applicationFrame)
        XCTAssertEqual(log.tokens, [token])
        XCTAssertNil(presenter.pendingCaptures[token])
    }

    func testFractionalRevealTracksTheNativeTargetWithoutMovingThePreview() throws {
        let log = CaptureLog()
        let presenter = presenter(log)
        presenter.reconcile(plan(warm: [token: display.size], pictured: true, scale: 2))
        try XCTUnwrap(log.completions.first)(image())
        var change = LayoutFrameChange(token: token, frame: display.insetBy(dx: 0, dy: 0.5), forceApply: false)
        change.settledColumnAxis = .vertical
        var landing = plan(scale: 2)
        landing.diff.frameChanges = [change]
        presenter.reconcile(landing)
        let picture = try XCTUnwrap(presenter.pictures[token])
        XCTAssertEqual(picture.geometry.frame, change.frame)
        XCTAssertEqual(picture.revealFrame, change.applicationFrame)
    }

    func testFailedLandingDoesNotCaptureOrRetryUnchangedKey() {
        let log = CaptureLog()
        let presenter = presenter(log)
        var landing = plan(warm: [token: display.size])
        landing.diff.frameChanges = [LayoutFrameChange(token: token, frame: display, forceApply: false)]
        presenter.reconcile(landing)
        presenter.frameApplicationEnded(token: token, targetFrame: display, applied: false)
        presenter.reconcile(landing)
        XCTAssertTrue(log.tokens.isEmpty)
    }

    func testPressureReleasesSpeculationWithoutRefillingAndKeepsMountedPicture() throws {
        let log = CaptureLog()
        let surface = Surface()
        let presenter = presenter(log, surface: surface)
        let other = WindowToken(pid: token.pid, windowId: token.windowId + 1)
        let warm = [token: display.size, other: display.size]
        presenter.reconcile(plan(warm: warm))
        for completion in log.completions { completion(try image()) }
        presenter.reconcile(plan(warm: warm, pictured: true))
        presenter.handleMemoryPressure(true)
        XCTAssertEqual(presenter.readyTokens, [token])
        presenter.reconcile(plan(warm: warm, pictured: true))
        XCTAssertEqual(log.tokens.count, warm.count)
        XCTAssertNotNil(surface.image)
        presenter.handleMemoryPressure(false)
        presenter.reconcile(plan(warm: warm, pictured: true))
        XCTAssertEqual(log.tokens.filter { $0 == other }, [other, other])
    }

    func testIneligibleHostedOrDeniedTokenNeverCapturesOrBecomesReady() {
        let log = CaptureLog()
        let presenter = NiriEdgePictures(
            capture: log.capture, isCaptureEligible: { _ in false }, activate: { _, _ in }
        )
        presenter.reconcile(plan(warm: [token: display.size], pictured: true))
        XCTAssertTrue(log.tokens.isEmpty)
        XCTAssertTrue(presenter.readyTokens.isEmpty)
        XCTAssertTrue(presenter.pictures.isEmpty)
    }

    func testResetAndContextChangeRejectStaleCompletion() throws {
        let log = CaptureLog()
        let presenter = presenter(log)
        presenter.reconcile(plan(warm: [token: display.size]))
        presenter.reset()
        log.completions[0](try image())
        XCTAssertTrue(presenter.readyTokens.isEmpty)
        presenter.reconcile(plan(warm: [token: display.size]))
        presenter.retainCurrentContexts { _, _, _, _ in false }
        log.completions[1](try image())
        XCTAssertTrue(presenter.readyTokens.isEmpty)
    }

    func testHorizontalAndInactivePlansDoNotPrewarm() {
        let log = CaptureLog()
        let presenter = presenter(log)
        presenter.reconcile(plan(warm: [token: display.size], orientation: .horizontal))
        var inactive = plan(warm: [token: display.size])
        inactive.isActiveWorkspace = false
        presenter.reconcile(inactive)
        XCTAssertTrue(log.tokens.isEmpty)
    }

    func testMotionImageSurvivesReversalAndDropsAtSettlement() throws {
        let log = CaptureLog()
        let presenter = presenter(log)
        let motion = plan(settled: false, motion: [token: display.size])
        presenter.reconcile(motion)
        log.completions[0](try image())
        presenter.reconcile(plan(settled: false))
        XCTAssertEqual(presenter.readyTokens, [token])
        presenter.reconcile(motion)
        XCTAssertEqual(log.tokens, [token])
        XCTAssertEqual(presenter.readyTokens, [token])
        presenter.reconcile(plan())
        XCTAssertTrue(presenter.readyTokens.isEmpty)
        XCTAssertTrue(presenter.capturedPictures.isEmpty)
    }

    func testBottomPictureRetiresAtSettledHideWithoutNativeReveal() throws {
        let log = CaptureLog()
        let surface = Surface()
        let presenter = presenter(log, surface: surface)
        var moving = plan(settled: false, motion: [token: display.size])
        moving.diff.edgeHiddenFrames[token] = display.offsetBy(
            dx: 0, dy: -display.height + NiriLayoutViewport.minimumNativeBottomVisibility / 2
        )
        presenter.reconcile(moving)
        log.completions[0](try image())
        XCTAssertNotNil(surface.image)
        var settled = plan()
        settled.diff.visibilityChanges = [.hide(token, side: AxisHideEdge.minimum.encodedHideSide)]
        presenter.reconcile(settled)
        XCTAssertTrue(surface.hidden)
        XCTAssertFalse(surface.destroyed)
        XCTAssertTrue(presenter.pictures.isEmpty)
        XCTAssertTrue(presenter.readyTokens.isEmpty)
    }

    func testCoverageIsIdenticalWithEmptyInFlightAndReadyCaches() throws {
        let source = HiddenPlacementMonitorContext(id: .init(displayId: 1), frame: display, visibleFrame: display)
        let otherFrame = display.offsetBy(dx: display.width * 2, dy: display.height * 2)
        let other = HiddenPlacementMonitorContext(id: .init(displayId: 2), frame: otherFrame, visibleFrame: otherFrame)
        let selectedSpan = display.height / 2
        for available in [false, true] {
            let input = NiriSettledCoverageEvaluator.Input(
                containerSpans: [selectedSpan, selectedSpan, display.height], selectedIndex: 1, activeIndex: 1,
                semanticOffset: 0, gap: 0, workingFrame: display, sourceMonitor: source, monitors: [source, other],
                orientation: .vertical, scale: 1, edgePicturesAvailable: available
            )
            let expected = available ? 0 : -(display.height - selectedSpan)
            let log = CaptureLog()
            let presenter = presenter(log)
            XCTAssertTrue(presenter.capturedPictures.isEmpty)
            XCTAssertEqual(NiriSettledCoverageEvaluator.bestOffset(for: input), expected)
            presenter.reconcile(plan(warm: [token: display.size]))
            XCTAssertEqual(log.tokens, [token])
            XCTAssertNotNil(presenter.capturedPictures[token])
            XCTAssertTrue(presenter.readyTokens.isEmpty)
            XCTAssertEqual(NiriSettledCoverageEvaluator.bestOffset(for: input), expected)
            log.completions[0](try image())
            XCTAssertEqual(presenter.readyTokens, [token])
            XCTAssertEqual(NiriSettledCoverageEvaluator.bestOffset(for: input), expected)
        }
    }

    func testTurningSharedEdgePreviewsOffDestroysTheirSpareSurfaces() {
        let factory = SurfaceFactory()
        let presenter = presenter(factory)
        let warm = [token: display.size, WindowToken(pid: token.pid, windowId: token.windowId + 1): display.size]
        presenter.reconcile(sharedEdgePlan(warm: warm, previews: true))
        XCTAssertEqual(presenter.spareSurfaces.count, warm.count)
        presenter.reconcile(sharedEdgePlan(warm: warm, previews: false))
        XCTAssertTrue(presenter.spareSurfaces.isEmpty)
        XCTAssertEqual(factory.made.filter(\.destroyed).count, warm.count)
    }

    func testTurningSharedEdgePreviewsOffKeepsSparesAPortraitWorkspaceStillWarms() {
        let factory = SurfaceFactory()
        let presenter = presenter(factory)
        let portraitWarm = [WindowToken(pid: token.pid, windowId: token.windowId + 1): display.size]
        let landscapeWarm = [token: display.size]
        presenter.reconcile(plan(warm: portraitWarm, workspace: WorkspaceDescriptor.ID()))
        presenter.reconcile(sharedEdgePlan(warm: landscapeWarm, previews: true))
        XCTAssertEqual(presenter.spareSurfaces.count, portraitWarm.count + landscapeWarm.count)
        presenter.reconcile(sharedEdgePlan(warm: landscapeWarm, previews: false))
        XCTAssertEqual(presenter.spareSurfaces.count, portraitWarm.count)
        XCTAssertEqual(factory.made.filter(\.destroyed).count, landscapeWarm.count)
    }

    func testLeavingAWorkspaceDestroysItsSpareSurfaces() {
        let factory = SurfaceFactory()
        let presenter = presenter(factory)
        let warm = [token: display.size]
        presenter.reconcile(sharedEdgePlan(warm: warm, previews: true))
        XCTAssertEqual(presenter.spareSurfaces.count, warm.count)
        presenter.retainWorkspaces([])
        XCTAssertTrue(presenter.spareSurfaces.isEmpty)
        XCTAssertEqual(factory.made.filter(\.destroyed).count, warm.count)
    }

    @MainActor
    private final class SurfaceFactory {
        var made: [Surface] = []

        func make() -> any NiriEdgePictureSurface {
            let surface = Surface()
            made.append(surface)
            return surface
        }
    }

    private func presenter(_ factory: SurfaceFactory) -> NiriEdgePictures {
        NiriEdgePictures(capture: CaptureLog().capture, makeSurface: factory.make, activate: { _, _ in })
    }

    private func sharedEdgePlan(warm: [WindowToken: CGSize], previews: Bool) -> WorkspaceLayoutPlan {
        var plan = plan(warm: warm, orientation: .horizontal)
        plan.diff.showsSharedEdgePreviews = previews
        return plan
    }

    private func presenter(_ log: CaptureLog, surface: Surface = Surface()) -> NiriEdgePictures {
        NiriEdgePictures(capture: log.capture, makeSurface: { surface }, activate: { _, _ in })
    }

    private var pictureFrame: CGRect {
        CGRect(x: display.minX, y: display.midY, width: display.width, height: display.height)
    }

    private func plan(
        settled: Bool = true,
        warm: [WindowToken: CGSize] = [:],
        motion: [WindowToken: CGSize] = [:],
        pictured: Bool = false,
        orientation: Monitor.Orientation = .vertical,
        workspace: WorkspaceDescriptor.ID? = nil,
        scale: CGFloat = 1
    ) -> WorkspaceLayoutPlan {
        let workspaceId = workspace ?? self.workspaceId
        var diff = WorkspaceLayoutDiff()
        diff.picturePreparation = NiriPicturePreparation(
            isSettled: settled, warmCandidates: warm, motionCandidates: motion
        )
        if pictured { diff.edgeHiddenFrames[token] = pictureFrame }
        return WorkspaceLayoutPlan(
            workspaceId: workspaceId,
            monitor: LayoutMonitorSnapshot(
                monitorId: .init(displayId: 1), displayId: 1, frame: display, visibleFrame: display,
                workingFrame: display, fullscreenLayoutFrame: display, scale: scale, orientation: orientation
            ),
            sessionPatch: WorkspaceSessionPatch(workspaceId: workspaceId), diff: diff,
            isAnimationTick: !settled
        )
    }

    private func image() throws -> CGImage {
        let components = 4
        let bitsPerComponent = 8
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: bitsPerComponent,
            bytesPerRow: components, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }
}

extension NiriPicturePrewarmingTests {
    func testSettledCarryKeepsTheCurrentCaptureAndRenewsALostWarmImage() throws {
        let log = CaptureLog()
        let presenter = presenter(log)
        var landing = plan(warm: [token: display.size])
        landing.diff.frameChanges = [.init(token: token, frame: display, forceApply: false)]
        let previousFrame = display
        let currentFrame = display.offsetBy(dx: display.width / 2, dy: 0)
        presenter.reconcile(landing)
        landing.diff.frameChanges = [.init(token: token, frame: currentFrame, forceApply: false)]
        presenter.reconcile(landing)

        presenter.frameApplicationEnded(token: token, targetFrame: previousFrame)
        XCTAssertTrue(log.tokens.isEmpty)
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: workspaceId))
        presenter.frameApplicationEnded(token: token, targetFrame: currentFrame)
        XCTAssertEqual(log.tokens, [token])
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: workspaceId))
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: WorkspaceDescriptor.ID()))
        try XCTUnwrap(log.completions.first)(image())
        XCTAssertEqual(presenter.readyTokens, [token])
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: workspaceId))

        presenter.handleMemoryPressure(true)
        presenter.handleMemoryPressure(false)
        XCTAssertTrue(presenter.readyTokens.isEmpty)
        XCTAssertTrue(presenter.requiresFullCarryDraw(in: workspaceId))
        presenter.reconcile(landing)
        presenter.frameApplicationEnded(token: token, targetFrame: currentFrame, applied: false)
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: workspaceId))
    }

    func testSettledCarryWaitsForAnEdgePictureUntilItRetires() throws {
        let log = CaptureLog()
        let surface = Surface()
        let presenter = presenter(log, surface: surface)
        let warm = [token: display.size]
        presenter.reconcile(plan(warm: warm))
        try XCTUnwrap(log.completions.first)(image())
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: workspaceId))

        presenter.reconcile(plan(warm: warm, pictured: true))
        XCTAssertNotNil(surface.image)
        XCTAssertTrue(presenter.requiresFullCarryDraw(in: workspaceId))
        presenter.reconcile(plan(warm: warm))
        XCTAssertTrue(surface.hidden)
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: workspaceId))
    }

    func testCarriedCaptureRetargetsOnlyAnEligiblePendingWindowInItsWorkspace() {
        let log = CaptureLog()
        let presenter = NiriEdgePictures(
            capture: log.capture, makeSurface: { Surface() }, isCaptureEligible: { _ in log.eligible },
            activate: { _, _ in }
        )
        let otherWorkspace = WorkspaceDescriptor.ID()
        var landing = plan(warm: [token: display.size])
        let change = LayoutFrameChange(token: token, frame: pictureFrame, forceApply: false)
        landing.diff.frameChanges = [.init(token: token, frame: display, forceApply: false)]
        presenter.reconcile(landing)
        presenter.updatePendingCapture(for: change, in: otherWorkspace)
        let otherWindow = WindowToken(pid: token.pid, windowId: token.windowId + 1)
        presenter.updatePendingCapture(
            for: .init(token: otherWindow, frame: pictureFrame, components: .position, forceApply: false),
            in: workspaceId
        )
        XCTAssertEqual(presenter.pendingCaptures[token]?.targetFrame, display)
        XCTAssertNil(presenter.capturedPictures[otherWindow])
        XCTAssertTrue(log.tokens.isEmpty)

        var transferred = plan(warm: [token: display.size], workspace: otherWorkspace)
        transferred.diff.frameChanges = [change]
        presenter.reconcile(transferred)
        XCTAssertTrue(presenter.requiresFullCarryDraw(in: workspaceId))
        XCTAssertFalse(presenter.requiresFullCarryDraw(in: otherWorkspace))

        log.eligible = false
        presenter.updatePendingCapture(for: change, in: otherWorkspace)
        XCTAssertNil(presenter.pendingCaptures[token])
        XCTAssertTrue(log.tokens.isEmpty)
    }
}
