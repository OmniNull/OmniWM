// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class NiriEdgePicturesTests: XCTestCase {
    private let workspaceId = WorkspaceDescriptor.ID()
    private let token = WindowToken(pid: 123, windowId: 456)
    private let displayFrame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    private var sharedEdgeFrame: CGRect {
        let width = displayFrame.width / 3
        return CGRect(
            x: displayFrame.maxX - width / 4, y: displayFrame.minY,
            width: width, height: displayFrame.height / 3
        )
    }

    private final class Surface: NiriEdgePictureSurface {
        let windowId: UInt32?
        let isVisibleForCapture = true
        var geometry: NiriEdgePictureGeometry?
        var activation: (@MainActor () -> Void)?
        var destroyed = false
        var hidden = false

        init(windowId: UInt32? = nil) {
            self.windowId = windowId
        }

        func update(
            geometry: NiriEdgePictureGeometry,
            content _: NiriPictureContent,
            activate: @escaping @MainActor () -> Void
        ) {
            self.geometry = geometry
            hidden = false
            activation = activate
        }

        func setOrderingTarget(_: Int?) {}
        func hide() {
            hidden = true
        }

        func destroy() {
            destroyed = true
        }
    }

    func testCaptureOnceUpdatesCropAndSelectsExactWindow() throws {
        var completions: [@MainActor (CGImage?) -> Void] = []
        var surfaces: [Surface] = []
        var selected: (WindowToken, WorkspaceDescriptor.ID)?
        let presenter = NiriEdgePictures(
            capture: { _, completion in completions.append(completion)
                return Task {}
            },
            makeSurface: { let surface = Surface()
                surfaces.append(surface)
                return surface
            },
            activate: { selected = ($0, $1) }
        )
        let frame = topFrame
        presenter.reconcile(plan(pictured: [token: frame]))
        XCTAssertEqual(completions.count, 1)
        XCTAssertTrue(surfaces.isEmpty)
        completions[0](try image())
        let surface = try XCTUnwrap(surfaces.first)
        XCTAssertEqual(surface.geometry?.visibleFrame, frame.intersection(displayFrame))
        XCTAssertEqual(surface.geometry?.pictureFrame, CGRect(origin: .zero, size: frame.size))
        let moved = frame.offsetBy(dx: 0, dy: -frame.height / 4)
        presenter.reconcile(plan(pictured: [token: moved]))
        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(surfaces.count, 1)
        XCTAssertEqual(surface.geometry?.frame, moved)
        surface.activation?()
        XCTAssertEqual(selected?.0, token)
        XCTAssertEqual(selected?.1, workspaceId)
        presenter.reset()
    }

    func testPortraitPreviewsSurviveUnverifiedAndRefusedRevealsAtBothEdges() throws {
        let captured = try image()
        let bottomFrame = topFrame.offsetBy(dx: 0, dy: displayFrame.minY - topFrame.midY)
        for frame in [topFrame, bottomFrame] {
            let surface = Surface()
            let presenter = NiriEdgePictures(
                capture: { _, completion in completion(captured)
                    return nil
                },
                makeSurface: { surface }, activate: { _, _ in }
            )
            let parked = plan(pictured: [token: frame])
            let native = frame.offsetBy(dx: 0, dy: displayFrame.midY - frame.midY)
            let reveal = plan(revealed: [token: native])
            presenter.reconcile(parked)
            presenter.reconcile(reveal)
            presenter.frameApplicationEnded(token: token, targetFrame: frame, confirmedFrame: frame)
            presenter.frameApplicationEnded(token: token, targetFrame: native, applied: false)
            presenter.frameApplicationEnded(token: token, targetFrame: native)
            XCTAssertFalse(surface.hidden)
            presenter.reconcile(parked)
            presenter.frameApplicationEnded(token: token, targetFrame: native, confirmedFrame: native)
            XCTAssertFalse(surface.hidden)
            presenter.reconcile(reveal)
            let retargeted = native.offsetBy(dx: 0, dy: FrameTolerance.frameWrite / 2)
            presenter.reconcile(plan(revealed: [token: retargeted]))
            presenter.frameApplicationEnded(token: token, targetFrame: native, confirmedFrame: native)
            XCTAssertTrue(surface.hidden)
            XCTAssertFalse(surface.destroyed)
        }
    }

    func testPortraitPictureAndItsRevealClipAtTheMenuInset() throws {
        let surface = Surface(windowId: UInt32(exactly: token.windowId))
        let still = try image()
        let presenter = NiriEdgePictures(
            capture: { _, complete in
                complete(still)
                return nil
            },
            makeSurface: { surface }, activate: { _, _ in }
        )
        let menuInset = displayFrame.height / 16
        let visible = CGRect(
            origin: displayFrame.origin,
            size: CGSize(width: displayFrame.width, height: displayFrame.height - menuInset)
        )
        presenter.reconcile(plan(pictured: [token: topFrame], visibleFrame: visible))
        XCTAssertEqual(surface.geometry?.panelFrame, topFrame.intersection(visible))
        let presentation = try XCTUnwrap(presenter.presentation(for: token))
        XCTAssertEqual(presentation.displayFrame, visible)
        XCTAssertTrue(presentation.clipsToSourceDisplay)
        let native = topFrame.offsetBy(dx: 0, dy: displayFrame.maxY - topFrame.maxY)
        presenter.reconcile(plan(revealed: [token: native], visibleFrame: visible))
        XCTAssertEqual(surface.geometry?.panelFrame, native.intersection(visible))
        let inside = native.offsetBy(dx: 0, dy: -menuInset)
        presenter.reconcile(plan(revealed: [token: inside], visibleFrame: visible))
        XCTAssertEqual(surface.geometry?.requiresDisplayClip, false)
    }

    @MainActor private final class CaptureState {
        var granted = false
    }

    func testSharedEdgePreviewWaitsForTheNativeWindowAndCancelsOnDisable() throws {
        let surface = Surface()
        let still = try image()
        let neighbor = displayFrame.offsetBy(dx: displayFrame.width, dy: 0)
        var selected: WindowToken?
        let presenter = NiriEdgePictures(
            capture: { _, finish in finish(still)
                return nil
            },
            makeSurface: { surface }, displayFrames: { [self] in [displayFrame, neighbor] },
            activate: { token, _ in selected = token }
        )
        defer { presenter.reset() }
        let overflow = sharedEdgeFrame
        var edge = plan(pictured: [token: overflow], orientation: .horizontal, scale: 2)
        edge.diff.showsSharedEdgePreviews = true
        presenter.reconcile(edge)
        XCTAssertEqual(surface.geometry?.panelFrame, overflow.intersection(displayFrame))
        surface.activation?()
        XCTAssertEqual(selected, token)
        let target = overflow.offsetBy(dx: displayFrame.maxX - overflow.maxX, dy: 0)
        var reveal = plan(revealed: [token: target], orientation: .horizontal, scale: 2)
        reveal.diff.showsSharedEdgePreviews = true
        presenter.reconcile(reveal)
        presenter.frameApplicationEnded(token: token, targetFrame: target, applied: false, confirmedFrame: target)
        XCTAssertFalse(surface.hidden)
        presenter.frameApplicationEnded(token: token, targetFrame: target)
        XCTAssertFalse(surface.hidden)
        let overlapping = target.offsetBy(dx: FrameTolerance.frameWrite / 2, dy: 0)
        XCTAssertTrue(axFrameMatches(overlapping, target: target, components: .all))
        presenter.frameApplicationEnded(token: token, targetFrame: target, confirmedFrame: overlapping)
        presenter.observeNativeReveal(token, frame: overlapping, generation: .zero)
        XCTAssertFalse(surface.hidden)
        presenter.reconcile(edge)
        presenter.observeNativeReveal(token, frame: target, generation: .zero)
        presenter.frameApplicationEnded(token: token, targetFrame: target, confirmedFrame: target)
        XCTAssertFalse(surface.hidden)
        presenter.reconcile(reveal)
        presenter.observeNativeReveal(
            token, frame: target.offsetBy(dx: -FrameTolerance.frameWrite / 2, dy: 0), generation: .zero
        )
        XCTAssertTrue(surface.hidden)

        presenter.reconcile(edge)
        presenter.reconcile(reveal)
        let accepted = target.insetBy(dx: FrameTolerance.frameWrite * 2, dy: 0)
        presenter.frameApplicationEnded(token: token, targetFrame: target, confirmedFrame: accepted)
        XCTAssertTrue(surface.hidden)
        XCTAssertNil(presenter.pictures[token])
        presenter.reconcile(edge)
        edge.diff.showsSharedEdgePreviews = false
        presenter.reconcile(edge)
        XCTAssertTrue(surface.destroyed)
    }

    func testSharedEdgeKeepsStillThroughMotionAndRestWithoutStartingLiveCapture() throws {
        let surface = Surface()
        let still = try image()
        let presenter = NiriEdgePictures(
            capture: { _, finish in finish(still)
                return nil
            },
            prepareStream: { _, _, _ in
                XCTFail("A horizontal shared-edge preview should use its still image")
                return nil
            },
            makeSurface: { surface }, activate: { _, _ in }
        )
        defer { presenter.reset() }
        let overflow = CGRect(x: displayFrame.maxX - 80, y: 20, width: 400, height: 240)
        var edge = plan(pictured: [token: overflow], orientation: .horizontal)
        edge.diff.showsSharedEdgePreviews = true
        edge.diff.picturePreparation = NiriPicturePreparation(isSettled: false)
        presenter.reconcile(edge)
        XCTAssertEqual(surface.geometry?.panelFrame.width, 80)
        edge.diff.edgeHiddenFrames[token] = overflow.offsetBy(dx: 20, dy: 0)
        edge.diff.picturePreparation = NiriPicturePreparation(isSettled: true)
        presenter.reconcile(edge)
        XCTAssertEqual(surface.geometry?.panelFrame.width, 60)
        XCTAssertTrue(presenter.pictures[token]?.content?.image === still)
    }

    func testUnverifiedFrameWaitsForTheCleanNativeObservation() async throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try await assertUnverifiedFrameWaitsForTheCleanNativeObservation(orientation)
        }
    }

    private func assertUnverifiedFrameWaitsForTheCleanNativeObservation(
        _ orientation: Monitor.Orientation
    ) async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWMNiriEdgePicturesTests")
        let manager = controller.workspaceManager
        let owner = Monitor(
            id: .init(displayId: 901), displayId: 901, frame: displayFrame, visibleFrame: displayFrame,
            hasNotch: false, name: "Source"
        )
        manager.applyMonitorConfigurationChange([owner])
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        manager.assignWorkspaceToMonitor(workspace, monitorId: owner.id)
        XCTAssertTrue(manager.setActiveWorkspace(workspace, on: owner.id))
        let sharedEdge = orientation == .horizontal
        controller.settings.niri.showSharedEdgePreviews = sharedEdge
        let window = WindowToken(pid: 962_001, windowId: 962_100)
        _ = WindowAdmissionTestSupport.track(window, in: workspace, controller: controller)
        let expectedWindow = try XCTUnwrap(manager.entry(for: window)?.axRef)
        let surface = Surface()
        let still = try image()
        let handler = controller.axEventHandler
        let presenter = NiriEdgePictures(
            capture: { _, complete in
                complete(still)
                return nil
            },
            makeSurface: { surface },
            activate: { _, _ in }
        )
        presenter.onPresentationEvent = { [weak handler] event in
            if case .lastRevealCleared = event {
                handler?.frameObservations.watchesNiriReveal = false
            }
        }
        controller.niriEdgePictures = presenter
        defer { presenter.reset() }
        let picturedFrame = sharedEdge ? sharedEdgeFrame : topFrame
        var edge = plan(pictured: [window: picturedFrame], orientation: orientation, scale: 2)
        edge.diff.showsSharedEdgePreviews = sharedEdge
        presenter.reconcile(edge)
        let target = picturedFrame.offsetBy(
            dx: sharedEdge ? displayFrame.maxX - picturedFrame.maxX : 0,
            dy: sharedEdge ? 0 : displayFrame.maxY - picturedFrame.maxY
        )
        var reveal = plan(revealed: [window: target], orientation: orientation, scale: 2)
        reveal.diff.showsSharedEdgePreviews = sharedEdge
        let windowId = UInt32(window.windowId)
        handler.frameObservations.query = { id in
            XCTAssertEqual(id, windowId)
            return WindowServerInfo(
                id: id, pid: window.pid, level: 0,
                frame: ScreenCoordinateSpace.toWindowServer(rect: target), isOrderedIn: true
            )
        }
        handler.handleFrameChanged(windowId: windowId)
        let earlierObservation = try XCTUnwrap(handler.frameObservations.byWindowId[windowId])
        presenter.reconcile(reveal, observingRevealsWith: handler)
        XCTAssertTrue(handler.frameObservations.watchesNiriReveal)
        controller.serviceLifecycleManager.handleFrameApplySucceeded(AXFrameApplyResult(
            pid: window.pid, windowId: window.windowId, expectedWindow: expectedWindow,
            targetFrame: target, currentFrameHint: nil,
            writeResult: AXFrameWriteResult(
                observedFrame: nil, writeOrder: .sizeThenPosition,
                sizeError: .success, positionError: .success, failureReason: nil
            )
        ))
        await earlierObservation.task.value
        XCTAssertFalse(surface.hidden)

        handler.handleFrameChanged(windowId: windowId)
        await (try XCTUnwrap(handler.frameObservations.byWindowId[windowId])).task.value
        XCTAssertTrue(surface.hidden)
        XCTAssertNil(presenter.pictures[window])
        XCTAssertFalse(handler.frameObservations.watchesNiriReveal)
    }

    func testSharedEdgeLayoutPlanParksAndSelectsThePicturedWindow() throws {
        var focused: [WindowToken] = []
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "SharedEdgePlans",
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { pid, id, _ in focused.append(WindowToken(pid: pid, windowId: Int(id))) },
                raiseWindow: { _ in }
            )
        )
        controller.setAnimationsEnabled(false, persist: false)
        let manager = controller.workspaceManager
        let owner = Monitor(
            id: .init(displayId: 901), displayId: 901, frame: displayFrame, visibleFrame: displayFrame,
            hasNotch: false, name: "Source"
        )
        let adjacent = displayFrame.offsetBy(dx: displayFrame.width, dy: displayFrame.height / 4)
        let neighbor = Monitor(
            id: .init(displayId: 902), displayId: 902, frame: adjacent, visibleFrame: adjacent,
            hasNotch: false, name: "Neighbor"
        )
        manager.applyMonitorConfigurationChange([owner, neighbor])
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        manager.assignWorkspaceToMonitor(workspace, monitorId: owner.id)
        _ = manager.setActiveWorkspace(workspace, on: owner.id)
        controller.settings.niri.showSharedEdgePreviews = true
        controller.enableNiriLayout()
        let handler = controller.niriLayoutHandler
        let engine = try XCTUnwrap(controller.niriEngine)
        let span = displayFrame.width * 2 / 3
        let tokens = (1 ... 3).map { WindowToken(pid: 962_001, windowId: 962_100 + $0) }
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            manager.withEngineMutationScope {
                let node = engine.addWindow(token: token, to: workspace, afterSelection: nil)
                let column = engine.column(of: node)
                column?.width = .fixed(span)
                column?.cachedWidth = span
            }
        }
        let still = try image()
        controller.niriEdgePictures = NiriEdgePictures(
            capture: { _, finish in
                finish(still)
                return nil
            },
            makeSurface: { Surface() }, displayFrames: { [owner.frame, adjacent] },
            activate: { [weak controller] token, workspace in controller?.activateEdgePicture(token, in: workspace) }
        )
        let native = CGRect(origin: owner.frame.origin, size: CGSize(width: span, height: owner.frame.height))
        controller.layoutRefreshController.fastFrameProvider = { _, _ in native }
        let selected = try XCTUnwrap(engine.findNode(for: tokens[1], in: workspace))
        let destination = try XCTUnwrap(engine.findNode(for: tokens[2], in: workspace))
        let captureState = CaptureState()
        let permission = ScreenCapturePermissionMonitor(
            preflight: { captureState.granted }, notificationCenter: NotificationCenter()
        )
        XCTAssertFalse(permission.isGranted)
        controller.observePictureCaptureState(controller.niriEdgePictures, permission: permission)
        var widths: [CGFloat] = []
        let samples: [(CGFloat, Bool, Bool)] = [
            (-140, false, true), (-100, false, true), (-100, true, true), (-100, true, false), (-100, true, true)
        ]
        for (offset, settled, granted) in samples {
            captureState.granted = granted
            XCTAssertEqual(permission.refresh(), granted)
            var state = ViewportState(activeColumnIndex: 1, selectedNodeId: selected.id)
            state.jumpOffset(to: offset)
            let snapshot = try XCTUnwrap(handler.makeWorkspaceSnapshot(
                workspaceId: workspace, monitor: owner,
                options: .init(
                    viewportState: state, useScrollAnimationPath: false, removalSeed: nil, isActiveWorkspace: true
                )
            ))
            XCTAssertEqual(snapshot.edgePictures.isAvailable, granted)
            let plan = handler.buildOnDemandLayoutPlan(
                snapshot: snapshot, engine: engine, monitor: owner, animationTime: settled ? nil : 0,
                settlesAnimation: settled
            )
            XCTAssertTrue(controller.layoutRefreshController.executeLayoutPlan(plan))
            XCTAssertEqual(manager.hiddenState(for: tokens[2])?.offscreenSide, .right)
            XCTAssertNil(manager.hiddenState(for: tokens[0])?.offscreenSide)
            guard granted else {
                XCTAssertNil(controller.niriEdgePictures.pictures[tokens[2]]?.surface)
                XCTAssertTrue(controller.settings.niri.showSharedEdgePreviews)
                continue
            }
            let panel = try XCTUnwrap(controller.niriEdgePictures.pictures[tokens[2]]?.surface as? Surface)
            let geometry = try XCTUnwrap(panel.geometry)
            XCTAssertEqual(geometry.panelFrame, geometry.frame.intersection(owner.frame))
            XCTAssertTrue(geometry.panelFrame.intersection(adjacent).isEmpty)
            widths.append(geometry.panelFrame.width)
        }
        XCTAssertGreaterThan(widths[1], widths[0])
        XCTAssertEqual(widths[1], widths[2])
        XCTAssertEqual(widths[2], widths[3])
        let panel = try XCTUnwrap(controller.niriEdgePictures.pictures[tokens[2]]?.surface as? Surface)
        controller.layoutRefreshController.resetState()
        try LayoutRefreshTestSupport.withBlocked(controller, in: workspace, reason: .layoutCommand) {
            panel.activation?()
            let landing = manager.niriViewportState(for: workspace)
            XCTAssertEqual(landing.selectedNodeId, destination.id)
            XCTAssertEqual(landing.activeColumnIndex, 2)
            let focus = try XCTUnwrap(
                controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions
                    .last
            )
            XCTAssertTrue(focus.isCurrent(using: manager))
            focus.runIfCurrent(using: manager)
            XCTAssertEqual(focused.last, destination.token)
        }
    }

    func testParkedHorizontalPictureRecoversAfterAnEmptyCaptureWithoutScrolling() throws {
        let surface = Surface()
        let still = try image()
        var completions: [@MainActor (CGImage?) -> Void] = []
        var scheduled: [@MainActor () -> Void] = []
        let presenter = NiriEdgePictures(
            capture: { _, finish in
                completions.append(finish)
                return Task {}
            },
            scheduleStillRetry: { _, action in
                scheduled.append(action)
                return Task {}
            },
            makeSurface: { surface },
            activate: { _, _ in }
        )
        defer { presenter.reset() }
        let frame = sharedEdgeFrame
        var edge = plan(pictured: [token: frame], orientation: .horizontal, scale: 2)
        edge.diff.showsSharedEdgePreviews = true
        presenter.reconcile(edge)
        XCTAssertNil(surface.geometry)
        XCTAssertTrue(scheduled.isEmpty)
        try XCTUnwrap(completions.first)(nil)
        try XCTUnwrap(scheduled.first)()
        try XCTUnwrap(completions.dropFirst().first)(still)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(surface.geometry?.panelFrame, frame.intersection(displayFrame))
        XCTAssertNil(presenter.pictures[token]?.captureRetry)
    }

    func testStillRetryExhaustsAndIgnoresCallbacksAfterRetirement() throws {
        for orientation in [Monitor.Orientation.horizontal, .vertical] {
            try assertStillRetryExhaustsAndIgnoresCallbacksAfterRetirement(orientation)
        }
    }

    private func assertStillRetryExhaustsAndIgnoresCallbacksAfterRetirement(
        _ orientation: Monitor.Orientation
    ) throws {
        var captures = 0
        var scheduled: [(delay: Duration, action: @MainActor () -> Void)] = []
        let presenter = NiriEdgePictures(
            capture: { _, finish in
                captures += 1
                finish(nil)
                return nil
            },
            scheduleStillRetry: { delay, action in
                scheduled.append((delay, action))
                return Task {}
            },
            makeSurface: { Surface() },
            activate: { _, _ in }
        )
        defer { presenter.reset() }
        let sharedEdge = orientation == .horizontal
        let frame = sharedEdge ? sharedEdgeFrame : topFrame
        var edge = plan(pictured: [token: frame], orientation: orientation, scale: 2)
        edge.diff.showsSharedEdgePreviews = sharedEdge
        presenter.reconcile(edge)
        for (index, delay) in NiriEdgePictures.stillRetryDelays.enumerated() {
            let retry = try XCTUnwrap(scheduled.dropFirst(index).first)
            XCTAssertEqual(retry.delay, delay)
            retry.action()
        }
        let exhaustedCaptures = 1 + NiriEdgePictures.stillRetryDelays.count
        XCTAssertEqual(captures, exhaustedCaptures)
        XCTAssertEqual(scheduled.count, NiriEdgePictures.stillRetryDelays.count)
        XCTAssertNil(presenter.pictures[token]?.captureRetry)
        XCTAssertNil(presenter.pictures[token]?.surface)
        presenter.reconcile(edge)
        XCTAssertEqual(captures, exhaustedCaptures)
        presenter.remove(token)
        presenter.reconcile(edge)
        XCTAssertEqual(captures, exhaustedCaptures + 1)
        let retiredRetry = try XCTUnwrap(scheduled.last?.action)
        presenter.reconcile(plan(orientation: orientation, scale: 2))
        retiredRetry()
        XCTAssertEqual(captures, exhaustedCaptures + 1)
        XCTAssertNil(presenter.pictures[token])
    }

    func testRetiredCaptureCannotPublishIntoNewPicture() throws {
        var completions: [@MainActor (CGImage?) -> Void] = []
        var surfaces: [Surface] = []
        let presenter = NiriEdgePictures(
            capture: { _, completion in completions.append(completion)
                return Task {}
            },
            makeSurface: { let surface = Surface()
                surfaces.append(surface)
                return surface
            },
            activate: { _, _ in }
        )
        presenter.reconcile(plan(pictured: [token: topFrame]))
        presenter.remove(token)
        presenter.reconcile(plan(pictured: [token: topFrame]))
        XCTAssertEqual(completions.count, 2)
        completions[0](try image())
        XCTAssertTrue(surfaces.isEmpty)
        completions[1](try image())
        XCTAssertEqual(surfaces.count, 1)
        presenter.retainWorkspaces([])
        XCTAssertTrue(try XCTUnwrap(surfaces.first).destroyed)
    }

    func testFailureDoesNotRetryAndHorizontalOrEmptyPlanRetires() throws {
        var captureCount = 0
        var surfaces: [Surface] = []
        let captured = try image()
        let presenter = NiriEdgePictures(
            capture: { _, completion in
                captureCount += 1
                completion(captureCount == 1 ? nil : captured)
                return nil
            },
            makeSurface: { let surface = Surface()
                surfaces.append(surface)
                return surface
            },
            activate: { _, _ in }
        )
        presenter.reconcile(plan(pictured: [token: topFrame]))
        presenter.reconcile(plan(pictured: [token: topFrame]))
        XCTAssertEqual(captureCount, 1)
        XCTAssertTrue(surfaces.isEmpty)
        presenter.reconcile(plan())
        presenter.reconcile(plan(pictured: [token: topFrame]))
        presenter.reconcile(plan(pictured: [token: topFrame], orientation: .horizontal))
        XCTAssertEqual(captureCount, 2)
        XCTAssertTrue(try XCTUnwrap(surfaces.first).destroyed)
    }

    func testChangedContextRetiresBeforeCaptureCanPublish() throws {
        var completion: (@MainActor (CGImage?) -> Void)?
        var surfaceCount = 0
        let presenter = NiriEdgePictures(
            capture: { _, ready in completion = ready
                return Task {}
            },
            makeSurface: { surfaceCount += 1
                return Surface()
            },
            activate: { _, _ in }
        )
        presenter.reconcile(plan(pictured: [token: topFrame]))
        var checkedToken: WindowToken?
        presenter.retainCurrentContexts { currentToken, _, _, _ in
            checkedToken = currentToken
            return false
        }
        XCTAssertEqual(checkedToken, token)
        try XCTUnwrap(completion)(image())
        XCTAssertEqual(surfaceCount, 0)
    }

    func testPictureAllowsGesturesButStillOwnsClicks() {
        let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "NiriEdgePicturesTests", ownedWindowRegistry: registry
        )
        registry.registerWindowNumber(
            surfaceId: "picture", policy: SurfacePolicy(
                kind: .niriEdgePicture, hitTestPolicy: .interactive,
                capturePolicy: .excluded, suppressesManagedFocusRecovery: false
            ), windowNumber: token.windowId, frameProvider: { self.displayFrame }, visibilityProvider: { true }
        )
        let point = displayFrame.center
        XCTAssertFalse(controller.mouseEventHandler.shouldBlockOwnWindowGestureInput(at: point))
        XCTAssertTrue(registry.contains(point: point, excluding: [.parkingEdgeMask]))
        XCTAssertTrue(registry.contains(windowNumber: token.windowId))
        XCTAssertFalse(registry.isCaptureEligible(windowNumber: token.windowId))
        XCTAssertTrue(controller.mouseEventHandler.shouldBlockOwnWindowInput(
            at: point, windowIdUnderPointer: token.windowId
        ))
        let coveringWindowId = token.windowId + 1
        XCTAssertFalse(controller.mouseEventHandler.shouldBlockOwnWindowInput(
            at: point, windowIdUnderPointer: coveringWindowId
        ))
    }

    func testPictureStaysBelowFloatingWindowsAndOnItsOwnSpace() {
        let window = NiriEdgePictureWindow()
        defer { window.destroy() }
        XCTAssertEqual(window.level, .normal)
        XCTAssertFalse(window.isFloatingPanel)
        XCTAssertFalse(window.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(window.collectionBehavior.contains(.fullScreenAuxiliary))
    }

    private var topFrame: CGRect {
        CGRect(
            x: displayFrame.width / 4,
            y: displayFrame.maxY - displayFrame.height / 4,
            width: displayFrame.width / 2,
            height: displayFrame.height / 2
        )
    }

    private func plan(
        pictured: [WindowToken: CGRect] = [:],
        revealed: [WindowToken: CGRect] = [:],
        orientation: Monitor.Orientation = .vertical, scale: CGFloat = 1, visibleFrame: CGRect? = nil
    ) -> WorkspaceLayoutPlan {
        var diff = WorkspaceLayoutDiff()
        diff.edgeHiddenFrames = pictured
        diff.frameChanges = revealed.map { LayoutFrameChange(token: $0.key, frame: $0.value, forceApply: false) }
        return WorkspaceLayoutPlan(
            workspaceId: workspaceId,
            monitor: LayoutMonitorSnapshot(
                monitorId: Monitor.ID(displayId: 1), displayId: 1,
                frame: displayFrame, visibleFrame: visibleFrame ?? displayFrame, workingFrame: displayFrame,
                fullscreenLayoutFrame: displayFrame, scale: scale, orientation: orientation
            ),
            sessionPatch: WorkspaceSessionPatch(workspaceId: workspaceId, viewportState: nil), diff: diff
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
