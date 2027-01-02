// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
@testable import OmniWM
import OmniWMLayerCorners
import QuartzCore
import XCTest

final class BorderSurfaceTests: XCTestCase {
    @MainActor
    private final class RecordingLayerPanel: BorderLayerPanel {
        var orders: [(NSWindow.OrderingMode, Int, Int)] = []
        var presentationEvents: [String] = []
        var invalidWindowNumber = false
        var borderUpdateCount = 0

        var surfaceFrame: CGRect {
            placedFrame ?? .null
        }

        var renderedCornerRadii: WindowCornerRadii {
            let radii = borderLayer.cornerRadii
            return WindowCornerRadii(
                topLeft: radii.topLeft.width, topRight: radii.topRight.width,
                bottomLeft: radii.bottomLeft.width, bottomRight: radii.bottomRight.width
            )
        }

        override func updateBorder(
            geometry: BorderConfig.ResolvedGeometry,
            cornerRadii: WindowCornerRadii,
            color: CGColor,
            scale: CGFloat
        ) {
            borderUpdateCount += 1
            super.updateBorder(geometry: geometry, cornerRadii: cornerRadii, color: color, scale: scale)
        }

        override var windowNumber: Int {
            invalidWindowNumber ? 0 : super.windowNumber
        }

        var shows = 0
        var hides = 0
        var closes = 0
        private var orderedInByAppKit = false

        override var isVisible: Bool {
            orderedInByAppKit
        }

        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
            orders.append((place, otherWin, level.rawValue))
        }

        override func orderFront(_ sender: Any?) {
            shows += 1
            orderedInByAppKit = true
            presentationEvents.append("show")
        }

        override func orderOut(_ sender: Any?) {
            hides += 1
            orderedInByAppKit = false
            super.orderOut(sender)
        }

        override func close() {
            closes += 1
            super.close()
        }
    }

    @MainActor
    private final class BorderOperationsRecorder {
        struct OrderCall: Equatable {
            let windowId: UInt32
            let targetWindowId: UInt32
            let level: Int
            let order: SkyLightWindowOrder
        }

        var layerPanels: [RecordingLayerPanel] = []
        var screencaptureExclusionCount = 0
        var windowInfoQueryCount = 0
        var backingScaleQueryCount = 0
        var backingScale: CGFloat = 2
        var screenFrame = CGRect(x: 0, y: 0, width: 5000, height: 5000)
        var orderCalls: [OrderCall] = []
        var orderQueries: [CGWindowID] = []
        var queriedOverlays: [[CGWindowID?]] = []
        var belowOnSecondCheck: Set<CGWindowID>? = []
        var failsNextCreation = false
        var windowInfoProvider: @MainActor (UInt32) -> WindowServerInfo? = {
            WindowServerInfo(id: $0, pid: 1234, level: 0, frame: .zero)
        }

        func overlaysBelow(_ target: CGWindowID, ring: CGWindowID?, rail: CGWindowID?) -> (ring: Bool, rail: Bool)? {
            orderQueries.append(target)
            queriedOverlays.append([ring, rail])
            let below = orderQueries.count == 2 ? belowOnSecondCheck : []
            return below.map { windows in
                (ring: ring.map(windows.contains) ?? false, rail: rail.map(windows.contains) ?? false)
            }
        }

        func operations() -> BorderWindow.Operations {
            BorderWindow.Operations(
                createLayerPanel: { [weak self] frame in
                    _ = NSApplication.shared
                    guard let panel = RecordingLayerPanel(frame: frame) else { return nil }
                    panel.invalidWindowNumber = self?.failsNextCreation == true
                    self?.failsNextCreation = false
                    self?.layerPanels.append(panel)
                    return panel
                },
                excludeFromScreencaptureSelection: { [weak self] _ in self?.screencaptureExclusionCount += 1 },
                queryWindowInfoDeferred: { [weak self] windowId in
                    guard let self else { return nil }
                    windowInfoQueryCount += 1
                    return windowInfoProvider(windowId)
                },
                backingScaleForFrame: { [weak self] _ in
                    guard let self else { return BorderWindow.Display(scale: 2, screenFrame: .null) }
                    backingScaleQueryCount += 1
                    return BorderWindow.Display(scale: backingScale, screenFrame: screenFrame)
                },
                orderWindow: { [weak self] wid, targetWid, order in
                    guard let self, let panel = layerPanels.first(where: { $0.windowNumber == Int(wid) }) else {
                        XCTFail("Direct order must use the owned panel")
                        return
                    }
                    panel.presentationEvents.append("order")
                    orderCalls.append(OrderCall(
                        windowId: wid, targetWindowId: targetWid, level: panel.level.rawValue, order: order
                    ))
                },
                orderPanel: { [weak self] panel, place, targetWid in
                    guard let self, let panel = panel as? RecordingLayerPanel else {
                        XCTFail("Direct order must use the owned panel")
                        return
                    }
                    panel.presentationEvents.append("order")
                    orderCalls.append(OrderCall(
                        windowId: UInt32(panel.windowNumber), targetWindowId: targetWid,
                        level: panel.level.rawValue, order: place == .above ? .above : .below
                    ))
                }
            )
        }
    }

    @MainActor
    private final class DeferredLevelProbe {
        var requests: [UInt32] = []
        var onRequest: (() -> Void)?
        private var continuation: CheckedContinuation<WindowServerInfo?, Never>?

        func query(_ windowId: UInt32) async -> WindowServerInfo? {
            await withCheckedContinuation {
                XCTAssertNil(continuation)
                continuation = $0
                requests.append(windowId)
                onRequest?()
            }
        }

        func complete(_ info: WindowServerInfo?) {
            let pending = continuation
            continuation = nil
            pending?.resume(returning: info)
        }

        func operations(_ recorder: BorderOperationsRecorder) -> BorderWindow.Operations {
            var operations = recorder.operations()
            operations.queryWindowInfoDeferred = { await self.query($0) }
            return operations
        }
    }

    @MainActor
    private final class DeferredCornerProbe {
        var requests: [WindowToken] = []
        var onRequest: (() -> Void)?
        private var continuation: CheckedContinuation<WindowCornerSample?, Error>?

        func query(_ token: WindowToken) async throws -> WindowCornerSample? {
            try await withCheckedThrowingContinuation {
                XCTAssertNil(continuation)
                continuation = $0
                requests.append(token)
                onRequest?()
            }
        }

        func complete(_ sample: WindowCornerSample?) {
            let pending = continuation
            continuation = nil
            pending?.resume(returning: sample)
        }

        func applier(_ recorder: BorderOperationsRecorder) -> BorderSurfaceApplier {
            BorderSurfaceApplier(
                borderWindowOperations: recorder.operations(),
                cornerSampleProvider: { try await self.query($0) }
            )
        }
    }

    @MainActor
    private func makeApplier(
        _ recorder: BorderOperationsRecorder,
        cornerSampleProvider: @escaping @MainActor (WindowToken) async throws -> WindowCornerSample? = { _ in nil }
    ) -> BorderSurfaceApplier {
        BorderSurfaceApplier(
            borderWindowOperations: recorder.operations(),
            cornerSampleProvider: cornerSampleProvider
        )
    }

    @MainActor
    private final class PictureSurface: NiriEdgePictureSurface {
        let windowId: UInt32?
        let isVisibleForCapture = true

        init(windowId: UInt32) {
            self.windowId = windowId
        }

        func update(
            geometry _: NiriEdgePictureGeometry,
            content _: NiriPictureContent,
            activate _: @escaping @MainActor () -> Void
        ) {}
        func setOrderingTarget(_: Int?) {}
        func hide() {}

        func destroy() {}
    }

    private let frame = CGRect(x: 10, y: 10, width: 200, height: 150)
    private let configRed = BorderConfig(
        enabled: true,
        width: 4,
        color: SettingsColor(red: 1, green: 0, blue: 0, alpha: 1),
        aboveWindows: true
    )
    private let configBlue = BorderConfig(
        enabled: true,
        width: 4,
        color: SettingsColor(red: 0, green: 0, blue: 1, alpha: 1),
        aboveWindows: true
    )

    private func token(windowId: Int = 77, pid: pid_t = 1234) -> WindowToken {
        WindowToken(pid: pid, windowId: windowId)
    }

    private func desired(
        _ config: BorderConfig,
        token: WindowToken? = nil,
        frame: CGRect? = nil
    ) -> DesiredBorderSurface {
        DesiredBorderSurface(token: token ?? self.token(), frame: frame ?? self.frame, config: config)
    }

    private func sample(
        _ radii: WindowCornerRadii,
        size: CGSize? = nil,
        source: WindowCornerSource = .resolved
    ) -> WindowCornerSample {
        WindowCornerSample(radii: radii, observedSize: size ?? frame.size, source: source)
    }

    @MainActor
    private func reconcileFixture(
        monitorSize: CGSize = CGSize(width: 1600, height: 1000)
    ) throws -> (controller: WMController, entry: WindowState) {
        let controller = WindowAdmissionTestSupport.controller(prefix: "BorderMotionQueryTests")
        controller.settings.workspaceBar.enabled = false
        controller.settings.borders.enabled = true
        let monitor = Monitor(
            id: .init(displayId: 814_101), displayId: 814_101,
            frame: CGRect(origin: .zero, size: monitorSize), visibleFrame: .zero,
            hasNotch: false, name: "Border Motion"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        controller.workspaceManager.assignWorkspaceToMonitor(workspaceId, monitorId: monitor.id)
        _ = controller.workspaceManager.setActiveWorkspace(workspaceId, on: monitor.id)
        _ = controller.workspaceManager.focusWorkspace(id: workspaceId)
        controller.workspaceManager.commitSpaceTopology(SpaceTopology(
            displays: [.init(displayIdentifier: String(monitor.displayId), spaceIds: [1], currentSpaceId: 1)],
            activeSpaceId: 1, fullscreenSpaceIds: [], windowSpace: [:]
        ))
        let token = WindowToken(pid: 814_102, windowId: 814_103)
        _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
        XCTAssertTrue(controller.workspaceManager.setManagedFocus(token, in: workspaceId))
        controller.hasStartedServices = true
        return (controller, try XCTUnwrap(controller.workspaceManager.entry(for: token)))
    }

    @MainActor
    private func startViewportMotion(_ controller: WMController, workspaceId: WorkspaceDescriptor.ID) {
        let previous = ViewportState()
        var next = previous
        next.springOffset(to: 500)
        controller.workspaceManager.animationDriver.reconcileViewportCommit(
            workspaceId: workspaceId, previous: previous, next: next,
            transition: next.offsetTransition, at: 0
        )
    }

    @MainActor
    func testScheduledReconcilesDrawDuringMotionAndSampleCornersAfterSettlement() async throws {
        for fullScene in [false, true] {
            let (controller, entry) = try reconcileFixture()
            let recorder = BorderOperationsRecorder()
            recorder.windowInfoProvider = { WindowServerInfo(id: $0, pid: entry.pid, level: 0, frame: .zero) }
            var queries = 0
            let applier = makeApplier(recorder) { _ in
                queries += 1
                return self.sample(WindowCornerRadii(uniform: 13))
            }
            let reconciler = SurfaceReconciler(controller: controller, borderApplier: applier)
            let resolved = expectation(description: "eligible corners resolved")
            let notify = applier.onCornerSampleResolved
            applier.onCornerSampleResolved = { notify?()
                resolved.fulfill()
            }
            defer {
                controller.hasStartedServices = false
                reconciler.cleanup()
            }
            startViewportMotion(controller, workspaceId: entry.workspaceId)
            if fullScene {
                reconciler.noteWorldChanged()
            } else {
                reconciler.noteBorderChanged()
            }

            reconciler.reconcileNow()

            XCTAssertEqual(queries, 0)
            XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)
            XCTAssertEqual(reconciler.appliedScene.border?.frame, frame)
            XCTAssertNotNil(recorder.layerPanels.first?.borderLayer.rimColor)
            XCTAssertFalse(reconciler.reconcileScheduled)
            XCTAssertFalse(controller.workspaceManager.animationDriver.tick(in: entry.workspaceId, at: 1000))
            reconciler.noteRestackOccurred()
            reconciler.reconcileAnimationTick()
            XCTAssertEqual(reconciler.pendingReconcileScope, .borderOnly)
            XCTAssertEqual(queries, 0)

            reconciler.reconcileNow()
            reconciler.noteBorderChanged()
            reconciler.reconcileNow()

            await fulfillment(of: [resolved], timeout: failureBound)
            reconciler.reconcileNow()
            XCTAssertEqual(queries, 1)
            XCTAssertNotNil(recorder.layerPanels.first?.borderLayer.rimColor)
            XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)
        }
    }

    @MainActor
    func testSettledCornerRefreshWaitsForPendingFrameVerification() async throws {
        let (controller, entry) = try reconcileFixture()
        let recorder = BorderOperationsRecorder()
        var queries = 0
        let pendingFrame = frame.offsetBy(dx: 20, dy: 0)
        let applier = makeApplier(recorder) { _ in
            queries += 1
            return self.sample(WindowCornerRadii(uniform: 13))
        }
        let reconciler = SurfaceReconciler(controller: controller, borderApplier: applier)
        let resolved = expectation(description: "eligible corners resolved")
        let notify = applier.onCornerSampleResolved
        applier.onCornerSampleResolved = { notify?()
            resolved.fulfill()
        }
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        startViewportMotion(controller, workspaceId: entry.workspaceId)
        let reference = try XCTUnwrap(entry.axRef)
        let request = try XCTUnwrap(controller.axManager.stageFrameWrite(for: AXFrameApplicationTarget(
            pid: entry.pid, window: reference, frame: pendingFrame
        )))
        XCTAssertFalse(controller.workspaceManager.animationDriver.tick(in: entry.workspaceId, at: 1000))
        reconciler.noteRestackOccurred()
        reconciler.reconcileNow()
        XCTAssertEqual(queries, 0)
        XCTAssertEqual(reconciler.appliedScene.border?.frame, pendingFrame)

        let result = WindowAdmissionTestSupport.successfulFrameResult(request: request)
        controller.axManager.handleFrameApplyResults([result])
        reconciler.handleVerifiedFrameApplySuccess(result)
        reconciler.reconcileNow()

        await fulfillment(of: [resolved], timeout: failureBound)
        reconciler.reconcileNow()
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)
    }

    @MainActor
    func testViewportMotionInAnotherWorkspaceDoesNotDeferBorderCorners() async throws {
        let (controller, entry) = try reconcileFixture()
        let recorder = BorderOperationsRecorder()
        var queries = 0
        let applier = makeApplier(recorder) { _ in
            queries += 1
            return self.sample(WindowCornerRadii(uniform: 13))
        }
        let reconciler = SurfaceReconciler(controller: controller, borderApplier: applier)
        let resolved = expectation(description: "eligible corners resolved")
        let notify = applier.onCornerSampleResolved
        applier.onCornerSampleResolved = { notify?()
            resolved.fulfill()
        }
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        startViewportMotion(controller, workspaceId: WorkspaceDescriptor.ID())
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()

        await fulfillment(of: [resolved], timeout: failureBound)
        reconciler.reconcileNow()
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)
    }

    @MainActor
    func testRepeatedIdenticalApplyIsNoOp() {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }

        _ = applier.apply(desired(configRed), forceOrdering: false)
        let cornersAfterFirst = recorder.layerPanels.first?.renderedCornerRadii
        let updatesAfterFirst = recorder.layerPanels.first?.borderUpdateCount
        let orderingAfterFirst = recorder.orderCalls.count

        _ = applier.apply(desired(configRed), forceOrdering: false)

        XCTAssertEqual(recorder.layerPanels.first?.renderedCornerRadii, cornersAfterFirst)
        XCTAssertEqual(recorder.layerPanels.first?.borderUpdateCount, updatesAfterFirst)
        XCTAssertEqual(recorder.orderCalls.count, orderingAfterFirst)
    }

    @MainActor
    func testForceOrderingReordersWithoutRedraw() {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }

        _ = applier.apply(desired(configRed), forceOrdering: false)
        let cornersAfterFirst = recorder.layerPanels.first?.renderedCornerRadii
        let updatesAfterFirst = recorder.layerPanels.first?.borderUpdateCount
        let moveAndOrdersAfterFirst = recorder.orderCalls.count

        _ = applier.apply(desired(configRed), forceOrdering: true)

        XCTAssertEqual(recorder.layerPanels.first?.renderedCornerRadii, cornersAfterFirst)
        XCTAssertEqual(recorder.layerPanels.first?.borderUpdateCount, updatesAfterFirst)
        XCTAssertGreaterThan(recorder.orderCalls.count, moveAndOrdersAfterFirst)
    }

    @MainActor
    func testFrameChangeOfAnOwnedFocusedWindowRedrawsTheBorder() throws {
        let (controller, entry) = try reconcileFixture()
        let unrelatedWindowId = entry.windowId + 1
        let surfaceIds = registerOwnedWindows([entry.windowId, unrelatedWindowId], in: controller)
        defer { unregisterOwnedWindows(surfaceIds, in: controller) }
        controller.surfaceReconciler.reconcileNow()
        XCTAssertFalse(controller.surfaceReconciler.reconcileScheduled)

        controller.axEventHandler.handleFrameChanged(windowId: UInt32(unrelatedWindowId))
        XCTAssertFalse(controller.surfaceReconciler.reconcileScheduled)

        controller.axEventHandler.handleFrameChanged(windowId: UInt32(entry.windowId))
        XCTAssertTrue(controller.surfaceReconciler.reconcileScheduled)
    }

    @MainActor
    func testFrameChangeOfAnOwnedFocusedWindowLeavesDisabledBordersAlone() throws {
        let (controller, entry) = try reconcileFixture()
        let surfaceIds = registerOwnedWindows([entry.windowId], in: controller)
        defer { unregisterOwnedWindows(surfaceIds, in: controller) }
        controller.settings.borders.enabled = false
        controller.borderSettingsChanged()
        controller.surfaceReconciler.reconcileNow()
        XCTAssertFalse(controller.surfaceReconciler.reconcileScheduled)

        controller.axEventHandler.handleFrameChanged(windowId: UInt32(entry.windowId))
        XCTAssertFalse(controller.surfaceReconciler.reconcileScheduled)
    }

    @MainActor
    private func registerOwnedWindows(_ windowIds: [Int], in controller: WMController) -> [String] {
        windowIds.map { windowId in
            let surfaceId = "owned-border-frame-\(windowId)"
            controller.ownedWindowRegistry.registerWindowNumber(
                surfaceId: surfaceId,
                policy: SurfacePolicy(
                    kind: .utility, hitTestPolicy: .frontmostInteractive, capturePolicy: .included,
                    suppressesManagedFocusRecovery: false
                ),
                windowNumber: windowId, frameProvider: { self.frame }, visibilityProvider: { true }
            )
            XCTAssertTrue(controller.isOwnedWindow(windowNumber: windowId))
            return surfaceId
        }
    }

    @MainActor
    private func unregisterOwnedWindows(_ surfaceIds: [String], in controller: WMController) {
        for surfaceId in surfaceIds {
            controller.ownedWindowRegistry.unregister(surfaceId: surfaceId)
        }
        controller.hasStartedServices = false
        controller.surfaceReconciler.cleanup()
    }

    @MainActor
    func testNativeOrderOutImmediatelyHidesOnlyTheMatchingBorder() throws {
        let (controller, entry) = try reconcileFixture()
        let recorder = BorderOperationsRecorder()
        let reconciler = SurfaceReconciler(controller: controller, borderApplier: makeApplier(recorder))
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)
        let orderCount = recorder.orderCalls.count

        reconciler.hideNativeBorder(for: WindowToken(pid: entry.pid, windowId: entry.windowId + 1))
        XCTAssertEqual(recorder.orderCalls.count, orderCount)
        XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)

        reconciler.hideNativeBorder(for: entry.token)
        XCTAssertEqual(recorder.orderCalls.count, orderCount + 1)
        XCTAssertEqual(recorder.orderCalls.last?.order, .out)
        XCTAssertNil(reconciler.appliedScene.border)
        XCTAssertFalse(reconciler.reconcileScheduled)
    }

    @MainActor
    func testAppRuleBorderPlacementOverridesTheGlobalSetting() throws {
        let (controller, entry) = try reconcileFixture()
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in self.frame })
        let cases: [(global: Bool, rule: BorderPlacement?, above: Bool)] = [
            (false, nil, false), (true, nil, true), (false, .above, true), (true, .below, false)
        ]
        for testCase in cases {
            controller.settings.borders.aboveWindows = testCase.global
            _ = controller.workspaceManager.addWindow(
                WindowAdmissionTestSupport.axRef(for: entry.token), pid: entry.pid, windowId: entry.windowId,
                to: entry.workspaceId, ruleEffects: ManagedWindowRuleEffects(borderPlacement: testCase.rule)
            )
            XCTAssertEqual(
                try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world)).config.aboveWindows,
                testCase.above
            )
        }
    }

    @MainActor
    func testARuleThatHidesTheFocusBorderDrawsNone() throws {
        let (controller, entry) = try reconcileFixture()
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in self.frame })
        for hides in [true, false] {
            _ = controller.workspaceManager.addWindow(
                WindowAdmissionTestSupport.axRef(for: entry.token), pid: entry.pid, windowId: entry.windowId,
                to: entry.workspaceId, ruleEffects: ManagedWindowRuleEffects(hidesFocusBorder: hides)
            )
            XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world) == nil, hides)
        }
    }

    @MainActor
    private struct InactiveFixture {
        let controller: WMController
        let focused: WindowState
        let others: [WindowToken]
        let focusRecorder = BorderOperationsRecorder()
        let recorder = BorderOperationsRecorder()
    }

    @MainActor
    private func inactiveFixture(others: Int) throws -> InactiveFixture {
        let (controller, focused) = try reconcileFixture()
        let tokens = (1 ... others).map { WindowToken(pid: focused.pid, windowId: focused.windowId + $0) }
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: focused.workspaceId, controller: controller)
            controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
        }
        XCTAssertTrue(controller.workspaceManager.setManagedFocus(focused.token, in: focused.workspaceId))
        controller.borderLiveBoundsProviderForTesting = { _ in self.frame }
        let fixture = InactiveFixture(controller: controller, focused: focused, others: tokens)
        let reconciler = SurfaceReconciler(
            controller: controller, borderApplier: makeApplier(fixture.focusRecorder)
        )
        reconciler.inactiveBorders.makeApplier = { id in
            BorderSurfaceApplier(
                surfaceID: id, borderWindowOperations: fixture.recorder.operations(), cornerSampleProvider: { _ in nil }
            )
        }
        controller.setSurfaceReconcilerForTesting(reconciler)
        controller.settings.borders.inactiveEnabled = true
        controller.borderSettingsChanged()
        reconciler.reconcileNow()
        return fixture
    }

    @MainActor
    func testUnfocusedWindowsGetInactiveBordersOnlyWhenEnabled() throws {
        let fixture = try inactiveFixture(others: 1)
        let (controller, focused, other) = (fixture.controller, fixture.focused, fixture.others[0])
        let reconciler = controller.surfaceReconciler
        defer { reconciler.cleanup() }
        for (isOn, bordersOn) in [(true, true), (false, true), (true, true), (true, false), (true, true)] {
            controller.settings.borders.enabled = bordersOn
            controller.settings.borders.inactiveEnabled = isOn
            controller.borderSettingsChanged()
            reconciler.reconcileNow()
            XCTAssertEqual(reconciler.inactiveBorders.isShown(other), isOn && bordersOn)
            XCTAssertFalse(reconciler.inactiveBorders.isShown(focused.token))
        }

        controller.settings.borders.gradient = .default
        controller.settings.borders.gradient?.enabled = true
        let world = WorldView(controller: controller)
        var bounds: InactiveBorderBounds?
        let surface = try XCTUnwrap(SurfaceDerivation.deriveInactiveBorder(
            for: XCTUnwrap(controller.workspaceManager.entry(for: other)), world: world,
            config: world.borderConfig, bounds: &bounds, place: .complete
        ))
        XCTAssertEqual(surface.config.color, BorderSettings.defaultInactiveColor)
        XCTAssertNil(surface.config.gradient)
        XCTAssertEqual(reconciler.appliedScene.border?.token, focused.token)

        XCTAssertTrue(controller.workspaceManager.setManagedFocus(other, in: focused.workspaceId))
        reconciler.reconcileNow()
        XCTAssertEqual(reconciler.appliedScene.border?.token, other)
        XCTAssertFalse(reconciler.inactiveBorders.isShown(other))
        XCTAssertTrue(reconciler.inactiveBorders.isShown(focused.token))
    }

    @MainActor
    func testInactiveBordersFollowMovingWindowsAndKeepOneBorderPerWindow() throws {
        let fixture = try inactiveFixture(others: 3)
        let (controller, others, recorder) = (fixture.controller, fixture.others, fixture.recorder)
        let (manager, reconciler) = (controller.workspaceManager, controller.surfaceReconciler)
        defer { reconciler.cleanup() }
        XCTAssertEqual(recorder.layerPanels.count, others.count)
        startViewportMotion(controller, workspaceId: fixture.focused.workspaceId)

        let sequence = manager.worldSeq
        for step in 1 ... 3 {
            let shifted = frame.offsetBy(dx: CGFloat(step) * frame.width, dy: 0)
            for token in others { controller.axManager.confirmFrameWrite(for: token.windowId, frame: shifted) }
            reconciler.reconcileAnimationTick()
            for panel in recorder.layerPanels {
                XCTAssertEqual(panel.placedFrame?.midX ?? 0, shifted.midX, accuracy: FrameTolerance.frameWrite)
            }
        }
        XCTAssertEqual(manager.worldSeq, sequence, "a step that only moves windows leaves the world alone")

        let hidden = others[1]
        manager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .workspaceInactive), for: hidden
        )
        reconciler.reconcileAnimationTick()
        XCTAssertEqual(others.map(reconciler.inactiveBorders.isShown), [true, false, true])
        manager.setHiddenState(nil, for: hidden)
        reconciler.reconcileAnimationTick()
        XCTAssertEqual(others.map(reconciler.inactiveBorders.isShown), [true, true, true])
        XCTAssertEqual(recorder.layerPanels.count, others.count)

        _ = manager.removeWindow(pid: hidden.pid, windowId: hidden.windowId)
        reconciler.reconcileAnimationTick()
        XCTAssertEqual(others.map(reconciler.inactiveBorders.isShown), [true, false, true])
    }

    @MainActor
    func testBordersOfTheWorkspaceInViewReuseThePanelsOfTheOneThatLeft() throws {
        let fixture = try inactiveFixture(others: 2)
        let (controller, recorder) = (fixture.controller, fixture.recorder)
        let (manager, reconciler) = (controller.workspaceManager, controller.surfaceReconciler)
        defer { reconciler.cleanup() }
        let display = try XCTUnwrap(manager.monitors.first?.id)
        let second = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        manager.assignWorkspaceToMonitor(second, monitorId: display)
        let lastWindow = fixture.others[1].windowId
        let arriving = (1 ... 3).map { WindowToken(pid: fixture.focused.pid, windowId: lastWindow + $0) }
        for token in arriving {
            _ = WindowAdmissionTestSupport.track(token, in: second, controller: controller)
            controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
        }
        let first = (workspace: fixture.focused.workspaceId, tokens: [fixture.focused.token] + fixture.others)
        for shown in [(workspace: second, tokens: arriving), first, (workspace: second, tokens: arriving)] {
            _ = manager.setActiveWorkspace(shown.workspace, on: display)
            XCTAssertTrue(manager.setManagedFocus(shown.tokens[0], in: shown.workspace))
            reconciler.reconcileNow()
            let withBorder = Set((first.tokens + arriving).filter(reconciler.inactiveBorders.isShown))
            XCTAssertEqual(withBorder, Set(shown.tokens.dropFirst()))
            XCTAssertEqual(recorder.layerPanels.count, fixture.others.count)
            XCTAssertTrue(recorder.layerPanels.allSatisfy { $0.closes == 0 })
        }
    }

    @MainActor
    func testAnInactiveBorderStaysAwayWhileMacOSHidesItsWindow() async throws {
        for returns in [true, false] {
            let fixture = try inactiveFixture(others: 1)
            let (controller, other) = (fixture.controller, fixture.others[0])
            let (reconciler, handler) = (controller.surfaceReconciler, controller.axEventHandler)
            let gate = LifecycleQueryGate()
            defer {
                gate.resume()
                handler.cleanup()
                controller.hasStartedServices = false
                reconciler.cleanup()
            }
            XCTAssertTrue(reconciler.inactiveBorders.isShown(other))
            let asked = expectation(description: "macOS is asked about the window")
            handler.lifecycleQueries.query = { _ in
                asked.fulfill()
                return await gate.wait()
            }
            let windowId = UInt32(other.windowId)
            handler.handleCGSEvent(.visibilityChanged(windowId: windowId, orderedIn: false))
            XCTAssertFalse(reconciler.inactiveBorders.isShown(other))
            await fulfillment(of: [asked], timeout: failureBound)
            reconciler.noteBorderChanged()
            reconciler.reconcileNow()
            XCTAssertFalse(reconciler.inactiveBorders.isShown(other))

            let answer = try XCTUnwrap(handler.lifecycleQueries.task)
            gate.resume(WindowServerInfo(
                id: windowId, pid: other.pid, level: 0, frame: frame, isOrderedIn: returns
            ))
            await answer.value
            if reconciler.reconcileScheduled { reconciler.reconcileNow() }
            XCTAssertEqual(reconciler.inactiveBorders.isShown(other), returns)
        }
    }

    @MainActor
    func testFocusedFloatingWindowUsesTheFloatingBorderColor() throws {
        let (controller, entry) = try reconcileFixture()
        let tiledColor = SettingsColor(red: 0.1, green: 0.4, blue: 0.9, alpha: 1)
        let floating = SettingsColor(red: 1, green: 0.7, blue: 0.25, alpha: 1)
        controller.settings.borders.color = tiledColor
        controller.settings.borders.floatingColor = floating
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in self.frame })
        XCTAssertEqual(try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world)).config.color, tiledColor)

        XCTAssertTrue(controller.workspaceManager.setWindowMode(.floating, for: entry.token))

        XCTAssertEqual(try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world)).config.color, floating)

        let changed = SettingsColor(red: 0.6, green: 0.3, blue: 1, alpha: 1)
        controller.settings.borders.floatingColor = changed
        XCTAssertEqual(try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world)).config.color, changed)

        let dark = SettingsColor(red: 0.2, green: 0.8, blue: 0.9, alpha: 1)
        controller.settings.borders.floatingDarkColor = dark
        controller.borderUsesDarkAppearance = true
        XCTAssertEqual(try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world)).config.color, dark)
        controller.borderUsesDarkAppearance = false

        XCTAssertTrue(controller.workspaceManager.setWindowMode(.tiling, for: entry.token))

        XCTAssertEqual(try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world)).config.color, tiledColor)
    }

    @MainActor
    func testFloatingColorFollowsAppearance() throws {
        let (controller, _) = try reconcileFixture()
        let borders = controller.settings.borders
        let light = SettingsColor(red: 1, green: 0.7, blue: 0.25, alpha: 1)
        let dark = SettingsColor(red: 0.2, green: 0.8, blue: 0.9, alpha: 1)
        func resolved(isDark: Bool) -> SettingsColor? {
            BorderConfig.from(settings: controller.settings, isDark: isDark).floatingColor
        }

        borders.floatingColor = light
        XCTAssertEqual(resolved(isDark: false), light)
        XCTAssertEqual(resolved(isDark: true), light)

        borders.floatingDarkColor = dark
        XCTAssertEqual(resolved(isDark: false), light)
        XCTAssertEqual(resolved(isDark: true), dark)

        borders.floatingColor = nil
        XCTAssertNil(resolved(isDark: false))
        XCTAssertEqual(resolved(isDark: true), dark)
    }

    @MainActor
    func testDesktopBorderHidesOnlyForFullscreenOnItsOwnDisplay() throws {
        let (controller, entry) = try reconcileFixture()
        let manager = controller.workspaceManager
        let monitor = try XCTUnwrap(manager.monitor(for: entry.workspaceId))
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in self.frame })
        let desktop: UInt64 = 1
        let otherDesktop: UInt64 = 2
        let fullscreen: UInt64 = 3
        var topology = SpaceTopology(
            displays: [
                .init(displayIdentifier: String(monitor.displayId), spaceIds: [desktop], currentSpaceId: desktop),
                .init(displayIdentifier: "other", spaceIds: [otherDesktop, fullscreen], currentSpaceId: fullscreen)
            ],
            activeSpaceId: fullscreen, fullscreenSpaceIds: [fullscreen], windowSpace: [entry.windowId: desktop]
        )
        manager.commitSpaceTopology(topology)
        let previous = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertEqual(previous.token, entry.token)
        var invalidated: [SessionSurfaceInvalidationScope] = []
        manager.onRuntimeInvalidation = { _, _, scope in invalidated.append(scope) }

        topology.displays[0].spaceIds.append(fullscreen)
        topology.displays[0].currentSpaceId = fullscreen
        topology.displays[1].spaceIds = [otherDesktop]
        topology.displays[1].currentSpaceId = otherDesktop
        manager.commitSpaceTopology(topology)

        XCTAssertEqual(invalidated, [.full])
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertNil(SurfaceDerivation.deriveAnimationBorder(world: world, previous: previous))

        invalidated = []
        topology.windowSpace[entry.windowId] = otherDesktop
        manager.commitSpaceTopology(topology)

        XCTAssertEqual(invalidated, [.border])
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.token, entry.token)

        invalidated = []
        topology.windowSpace[entry.windowId] = desktop
        manager.commitSpaceTopology(topology)

        XCTAssertEqual(invalidated, [.border])
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))

        invalidated = []
        topology.displays[0].currentSpaceId = desktop
        topology.activeSpaceId = desktop
        manager.commitSpaceTopology(topology)

        XCTAssertEqual(invalidated, [.full])
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.token, entry.token)
    }

    @MainActor
    func testMouseUpRestoresACoveredFocusBorderWithoutATabRail() async throws {
        let (controller, entry) = try reconcileFixture()
        controller.settings.borders.aboveWindows = true
        let recorder = BorderOperationsRecorder()
        recorder.windowInfoProvider = { WindowServerInfo(id: $0, pid: entry.pid, level: 0, frame: .zero) }
        let applier = makeApplier(recorder) { _ in self.sample(WindowCornerRadii(uniform: 13)) }
        let reconciler = SurfaceReconciler(
            controller: controller,
            borderApplier: applier,
            overlaysBelow: recorder.overlaysBelow
        )
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        reconciler.reconcileNow()
        await applier.cornerQueryTask?.value
        reconciler.reconcileNow()

        let target = UInt32(entry.windowId)
        let ring = try XCTUnwrap(reconciler.ringWindowId(orderedAbove: target))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let updates = panel.borderUpdateCount
        let previousOrders = recorder.orderCalls.count

        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.offsetBy(dx: frame.width, dy: 0).center, in: controller)
        XCTAssertNil(reconciler.overlayOrderCheckTask)

        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        await reconciler.overlayOrderCheckTask?.value
        XCTAssertEqual(recorder.orderQueries, [target, target])
        XCTAssertEqual(recorder.queriedOverlays, [[ring, nil], [ring, nil]])
        XCTAssertEqual(recorder.orderCalls.count, previousOrders)

        recorder.orderQueries = []
        recorder.queriedOverlays = []
        recorder.belowOnSecondCheck = [ring]
        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        await reconciler.overlayOrderCheckTask?.value
        reconciler.reconcileNow()

        XCTAssertEqual(recorder.orderQueries, [target, target])
        XCTAssertEqual(recorder.queriedOverlays, [[ring, nil], [ring, nil]])
        XCTAssertEqual(recorder.orderCalls.count, previousOrders + 1)
        XCTAssertEqual(recorder.orderCalls.last?.targetWindowId, target)
        XCTAssertEqual(recorder.orderCalls.last?.order, .above)
        XCTAssertEqual(panel.borderUpdateCount, updates)

        recorder.orderQueries = []
        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        let pendingCheck = try XCTUnwrap(reconciler.overlayOrderCheckTask)
        _ = controller.workspaceManager.clearNativeFocusOwner()
        await pendingCheck.value
        XCTAssertTrue(recorder.orderQueries.isEmpty)
    }

    @MainActor
    func testMouseUpRestoresFocusBorderOnlyWhenWindowServerReportsItBelowTheTarget() async throws {
        let (controller, entry) = try reconcileFixture()
        controller.settings.borders.aboveWindows = true
        controller.settings.tabRailMode = .overlay
        let manager = controller.tabRailManager
        let info = TabRailInfo(
            workspaceId: entry.workspaceId, owner: .niriColumn(NodeId()), plannedSeq: 1,
            tileFrame: frame, tabCount: 2, activeVisualIndex: 0, activeWindowId: entry.windowId
        )
        let recorder = BorderOperationsRecorder()
        recorder.windowInfoProvider = { WindowServerInfo(id: $0, pid: entry.pid, level: 0, frame: .zero) }
        let applier = makeApplier(recorder) { _ in self.sample(WindowCornerRadii(uniform: 13)) }
        let reconciler = SurfaceReconciler(
            controller: controller,
            borderApplier: applier,
            applyTabRails: { _, _, force in manager.updateRails([info], forceOrdering: force) },
            overlaysBelow: recorder.overlaysBelow
        )
        defer {
            manager.removeAll()
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        reconciler.reconcileNow()
        await applier.cornerQueryTask?.value
        reconciler.reconcileNow()

        let target = UInt32(entry.windowId)
        let ring = try XCTUnwrap(reconciler.ringWindowId(orderedAbove: target))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let updates = panel.borderUpdateCount
        let previousOrders = recorder.orderCalls.count
        manager.updateRails([info])
        let rail = try XCTUnwrap(manager.existingWindow(for: info.key) as? TabRailWindow)
        let railID = try XCTUnwrap(CGWindowID(exactly: rail.windowNumber))
        var railOrders: [UInt32] = []
        manager.ringOrderedAbove = { id in
            railOrders.append(id)
            return ring
        }

        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.offsetBy(dx: frame.width, dy: 0).center, in: controller)
        XCTAssertNil(reconciler.overlayOrderCheckTask)

        func checkOrdering(below: Set<CGWindowID>?, line: UInt = #line) async {
            recorder.orderQueries = []
            recorder.queriedOverlays = []
            recorder.belowOnSecondCheck = below
            reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
            await reconciler.overlayOrderCheckTask?.value
            XCTAssertEqual(recorder.orderQueries, [target, target], line: line)
            XCTAssertEqual(recorder.queriedOverlays, [[ring, railID], [ring, railID]], line: line)
        }

        await checkOrdering(below: [])
        await checkOrdering(below: nil)
        XCTAssertTrue(railOrders.isEmpty)
        XCTAssertEqual(recorder.orderCalls.count, previousOrders)

        await checkOrdering(below: [railID])
        XCTAssertEqual(railOrders, [target])
        XCTAssertEqual(recorder.orderCalls.count, previousOrders)

        let moved = frame.offsetBy(dx: frame.width, dy: 0)
        manager.applyAnimationGeometry([TabRailGeometryCommand(
            key: info.key,
            tileFrame: moved,
            visibleTileFrame: moved
        )])
        let animatedFrame = rail.appliedFrame
        await checkOrdering(below: [ring, railID])
        reconciler.reconcileNow()

        XCTAssertEqual(rail.appliedFrame, animatedFrame)
        XCTAssertTrue(rail.isOrderedAbove(entry.windowId, at: moved.center))
        XCTAssertFalse(rail.isOrderedAbove(entry.windowId, at: frame.center))
        XCTAssertEqual(railOrders, [target, target])
        XCTAssertEqual(recorder.orderCalls.count, previousOrders + 1)
        XCTAssertEqual(recorder.orderCalls.last?.targetWindowId, target)
        XCTAssertEqual(recorder.orderCalls.last?.order, .above)
        XCTAssertEqual(panel.borderUpdateCount, updates)

        await checkOrdering(below: [ring])
        XCTAssertEqual(recorder.orderCalls.count, previousOrders + 2)
        XCTAssertEqual(railOrders, [target, target])
        XCTAssertEqual(rail.appliedFrame, animatedFrame)

        recorder.orderQueries = []
        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        let pendingCheck = try XCTUnwrap(reconciler.overlayOrderCheckTask)
        _ = controller.workspaceManager.clearNativeFocusOwner()
        await pendingCheck.value
        XCTAssertTrue(recorder.orderQueries.isEmpty)
    }

    @MainActor
    func testOnlyLatestOverlaySelectionGetsBothChecksAfterNativeFocus() async throws {
        let (controller, entry) = try reconcileFixture()
        controller.settings.borders.enabled = false
        controller.settings.tabRailMode = .overlay
        let workspace = controller.workspaceManager
        let manager = controller.tabRailManager
        let selected = WindowToken(pid: entry.pid, windowId: entry.windowId + 1)
        _ = WindowAdmissionTestSupport.track(selected, in: entry.workspaceId, controller: controller)
        let owner = TabRailOwner.niriColumn(NodeId())
        func show(_ token: WindowToken) throws -> CGWindowID {
            let info = TabRailInfo(
                workspaceId: entry.workspaceId, owner: owner, plannedSeq: 1,
                tileFrame: frame, tabCount: 2, activeVisualIndex: token == selected ? 1 : 0,
                activeWindowId: token.windowId
            )
            manager.updateRails([info])
            let rail = try XCTUnwrap(manager.existingWindow(for: info.key) as? TabRailWindow)
            return try XCTUnwrap(CGWindowID(exactly: rail.windowNumber))
        }
        let recorder = BorderOperationsRecorder()
        let reconciler = SurfaceReconciler(
            controller: controller, applyTabRails: { _, _, _ in }, overlaysBelow: recorder.overlaysBelow
        )
        defer {
            manager.removeAll()
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        _ = try show(entry.token)
        reconciler.noteTabSelection(selected)
        XCTAssertNil(reconciler.overlayOrderCheckTask)
        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        XCTAssertTrue(workspace.setManagedFocus(selected, in: entry.workspaceId))
        recorder.belowOnSecondCheck = [try show(selected)]
        var orders: [UInt32] = []
        manager.ringOrderedAbove = { target in
            orders.append(target)
            return nil
        }
        reconciler.noteSessionStateChanged(.border)
        await reconciler.overlayOrderCheckTask?.value
        let target = CGWindowID(selected.windowId)
        XCTAssertEqual(recorder.orderQueries, [target, target])
        XCTAssertEqual(orders, [target])

        recorder.orderQueries = []
        reconciler.noteTabSelection(entry.token)
        reconciler.noteTabSelection(selected)
        let check = try XCTUnwrap(reconciler.overlayOrderCheckTask)
        XCTAssertTrue(workspace.setManagedFocus(entry.token, in: entry.workspaceId))
        manager.ringOrderedAbove = nil
        _ = try show(entry.token)
        reconciler.noteSessionStateChanged(.border)
        await check.value
        await reconciler.overlayOrderCheckTask?.value
        XCTAssertTrue(recorder.orderQueries.isEmpty)
        XCTAssertEqual(orders, [target])
    }

    @MainActor
    func testMouseUpOnAnOwnedRailStillChecksItsOrdering() throws {
        let (controller, entry) = try reconcileFixture()
        controller.settings.borders.enabled = false
        controller.settings.tabRailMode = .overlay
        let manager = controller.tabRailManager
        defer {
            controller.hasStartedServices = false
            controller.surfaceReconciler.cleanup()
            manager.removeAll()
        }
        let info = TabRailInfo(
            workspaceId: entry.workspaceId, owner: .niriColumn(NodeId()), plannedSeq: 1,
            tileFrame: frame, tabCount: 2, activeVisualIndex: 0, activeWindowId: entry.windowId
        )
        manager.updateRails([info])
        let rail = try XCTUnwrap(manager.existingWindow(for: info.key) as? TabRailWindow)
        let point = rail.appliedFrame.intersection(frame).center
        XCTAssertTrue(controller.mouseEventHandler.shouldBlockOwnWindowInput(at: point))
        controller.mouseEventHandler.dispatchMouseUp(at: point)
        XCTAssertNotNil(controller.surfaceReconciler.overlayOrderCheckTask)
    }

    @MainActor
    func testMouseUpRestoresAnOverlaidTabRailWithoutAnAboveWindowBorder() async throws {
        let (controller, entry) = try reconcileFixture()
        controller.settings.borders.enabled = false
        let recorder = BorderOperationsRecorder()
        let manager = controller.tabRailManager
        let info = TabRailInfo(
            workspaceId: entry.workspaceId, owner: .niriColumn(NodeId()), plannedSeq: 1,
            tileFrame: frame, tabCount: 2, activeVisualIndex: 0, activeWindowId: entry.windowId
        )
        let reconciler = SurfaceReconciler(
            controller: controller,
            applyTabRails: { _, _, force in
                if force { manager.updateRails([info], forceOrdering: true) }
            },
            overlaysBelow: recorder.overlaysBelow
        )
        defer {
            manager.removeAll()
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        manager.updateRails([info])
        let rail = try XCTUnwrap(manager.existingWindow(for: info.key) as? TabRailWindow)
        let target = CGWindowID(entry.windowId)
        recorder.belowOnSecondCheck = [try XCTUnwrap(CGWindowID(exactly: rail.windowNumber))]

        controller.settings.tabRailMode = .reserved
        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        XCTAssertNil(reconciler.overlayOrderCheckTask)
        controller.settings.tabRailMode = .overlay
        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.offsetBy(dx: frame.width, dy: 0).center, in: controller)
        XCTAssertNil(reconciler.overlayOrderCheckTask)

        reconciler.recheckOverlayOrderingAfterMouseUp(at: frame.center, in: controller)
        let moved = frame.offsetBy(dx: frame.width, dy: 0)
        let expectedFrame = rail.appliedFrame.offsetBy(dx: frame.width, dy: 0)
        manager.applyAnimationGeometry([TabRailGeometryCommand(
            key: info.key,
            tileFrame: moved,
            visibleTileFrame: moved
        )])
        var orders: [UInt32] = []
        manager.ringOrderedAbove = { target in
            orders.append(target)
            return nil
        }
        await reconciler.overlayOrderCheckTask?.value
        XCTAssertEqual(recorder.orderQueries, [target, target])
        let railID = try XCTUnwrap(CGWindowID(exactly: rail.windowNumber))
        XCTAssertEqual(recorder.queriedOverlays, [[nil, railID], [nil, railID]])
        XCTAssertEqual(orders, [CGWindowID(entry.windowId)])
        XCTAssertEqual(rail.appliedFrame, expectedFrame)

        recorder.orderQueries = []
        reconciler.recheckOverlayOrderingAfterMouseUp(at: moved.center, in: controller)
        let pending = try XCTUnwrap(reconciler.overlayOrderCheckTask)
        manager.removeAll()
        await pending.value
        XCTAssertTrue(recorder.orderQueries.isEmpty)
    }

    @MainActor
    func testFailedCreateReturnsFalseThenRetries() {
        let recorder = BorderOperationsRecorder()
        recorder.failsNextCreation = true
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }

        let firstApplied = applier.apply(desired(configRed), forceOrdering: false)
        XCTAssertFalse(firstApplied.didApply)
        XCTAssertEqual(recorder.layerPanels.first?.closes, 1)

        let secondApplied = applier.apply(desired(configRed), forceOrdering: false)
        XCTAssertTrue(secondApplied.didApply)
        XCTAssertEqual(recorder.layerPanels.count, 2)
        XCTAssertTrue(SurfaceCoordinator.shared.contains(windowNumber: recorder.layerPanels[1].windowNumber))
    }

    @MainActor
    func testUnavailableNativeRendererDoesNotPublishOrOrderASurface() {
        let recorder = BorderOperationsRecorder()
        var operations = recorder.operations()
        operations.createLayerPanel = { _ in nil }
        let window = BorderWindow(config: configRed, operations: operations)

        XCTAssertFalse(window.update(frame: frame, targetToken: token()))
        XCTAssertNil(window.windowId)
        XCTAssertNil(window.frameOnScreen)
        XCTAssertTrue(recorder.layerPanels.isEmpty)
        XCTAssertTrue(recorder.orderCalls.isEmpty)
        XCTAssertEqual(recorder.screencaptureExclusionCount, 0)
        XCTAssertEqual(recorder.windowInfoQueryCount, 0)
    }

    @MainActor
    func testConfigResyncedAfterHide() {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }

        _ = applier.apply(desired(configRed), forceOrdering: false)
        _ = applier.apply(nil, forceOrdering: false)
        XCTAssertEqual(recorder.layerPanels.first?.borderLayer.rimColor?.components, [1, 0, 0, 1])

        _ = applier.apply(desired(configBlue), forceOrdering: false)

        XCTAssertEqual(recorder.layerPanels.first?.borderLayer.rimColor?.components, [0, 0, 1, 1])
    }

    @MainActor
    func testAHiddenBorderDrawsNothingUntilItIsShownAgain() throws {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }
        _ = applier.apply(desired(configRed), forceOrdering: false)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        for _ in 1 ... 2 {
            XCTAssertFalse(panel.isContentHidden)
            _ = applier.apply(nil, forceOrdering: false)
            XCTAssertTrue(panel.isContentHidden, "macOS can still order a new panel in after it was hidden")
            _ = applier.apply(desired(configRed), forceOrdering: false)
        }
    }

    @MainActor
    func testLayerBorderPreservesSurfaceLifecycle() throws {
        let recorder = BorderOperationsRecorder()
        let applier = BorderSurfaceApplier(
            borderWindowOperations: recorder.operations(),
            cornerSampleProvider: { _ in nil }
        )
        defer { applier.cleanup() }
        XCTAssertTrue(applier.apply(desired(configRed), forceOrdering: false).didApply)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let id = panel.windowNumber
        XCTAssertTrue(SurfaceCoordinator.shared.contains(windowNumber: id))
        XCTAssertFalse(SurfaceCoordinator.shared.isCaptureEligible(windowNumber: id))
        XCTAssertEqual(recorder.screencaptureExclusionCount, 1)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.hasShadow)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertEqual(panel.animationBehavior, .none)
        XCTAssertFalse(panel.isRestorable)
        XCTAssertEqual(panel.borderLayer.cornerCurve, .continuous)
        XCTAssertNil(panel.borderLayer.backgroundColor)
        XCTAssertNil(panel.borderLayer.contents)
        XCTAssertNil(panel.borderLayer.mask)
        XCTAssertFalse(panel.borderLayer.isGeometryFlipped)
        XCTAssertNil(panel.borderLayer.animationKeys())
        for key in ["rimWidth", "rimColor", "cornerRadii", "bounds", "position", "contentsScale"] {
            XCTAssertTrue(panel.borderLayer.actions?[key] is NSNull)
        }
        XCTAssertTrue(panel.orders.isEmpty)
        XCTAssertEqual(panel.shows, 1)
        XCTAssertEqual(panel.presentationEvents, ["show", "order"])
        XCTAssertEqual(recorder.orderCalls.count, 1)
        XCTAssertEqual(recorder.orderCalls[0].order, .below)
        XCTAssertEqual(recorder.orderCalls[0].targetWindowId, UInt32(token().windowId))

        _ = applier.apply(nil, forceOrdering: false)
        XCTAssertEqual(panel.hides, 0)
        XCTAssertEqual(recorder.orderCalls.count, 2)
        XCTAssertEqual(recorder.orderCalls[1].order, .out)
        XCTAssertEqual(recorder.orderCalls[1].targetWindowId, 0)
        XCTAssertFalse(SurfaceCoordinator.shared.contains(windowNumber: id))
        _ = applier.apply(desired(configBlue), forceOrdering: false)
        XCTAssertEqual(recorder.layerPanels.count, 1)
        XCTAssertEqual(panel.shows, 1)
        XCTAssertEqual(panel.hides, 0)
        XCTAssertEqual(panel.presentationEvents, ["show", "order", "order", "order", "order"])
        XCTAssertEqual(recorder.orderCalls.count, 4)
        XCTAssertEqual(Array(recorder.orderCalls[2...].map(\.order)), [.below, .below])
        XCTAssertEqual(Array(recorder.orderCalls[2...].map(\.targetWindowId)), [
            UInt32(token().windowId), UInt32(token().windowId)
        ])
        XCTAssertTrue(SurfaceCoordinator.shared.contains(windowNumber: id))
        applier.cleanup()
        XCTAssertEqual(panel.closes, 1)
        XCTAssertFalse(SurfaceCoordinator.shared.contains(windowNumber: id))
    }

    @MainActor
    func testWorkspaceBorderFadeHonorsMotionAndClearsOnRetarget() throws {
        let (controller, entry) = try reconcileFixture()
        let recorder = BorderOperationsRecorder()
        let applier = BorderSurfaceApplier(
            borderWindowOperations: recorder.operations(),
            cornerSampleProvider: { _ in nil }
        )
        let reconciler = SurfaceReconciler(controller: controller, borderApplier: applier)
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let root = try XCTUnwrap(panel.gradientStrokeLayer.superlayer)
        root.speed = .zero
        panel.borderLayer.speed = .zero
        reconciler.fadeFocusBorder(afterSwitchTo: entry.workspaceId)
        XCTAssertNil(root.animationKeys())
        controller.settings.workspaces.focusBorderFadeIn = true
        controller.motionPolicy.systemReducesMotion = true
        reconciler.fadeFocusBorder(afterSwitchTo: entry.workspaceId)
        XCTAssertNil(root.animationKeys())

        controller.motionPolicy.systemReducesMotion = false
        let chosenDuration = FocusBorderFadeDuration.range.upperBound
        controller.settings.workspaces.focusBorderFadeInDuration = chosenDuration
        reconciler.fadeFocusBorder(afterSwitchTo: entry.workspaceId)
        let key = try XCTUnwrap(root.animationKeys()?.first)
        let fade = try XCTUnwrap(root.animation(forKey: key) as? CABasicAnimation)
        let hiddenOpacity = 0.0
        let visibleOpacity = 1.0
        XCTAssertEqual(fade.duration, chosenDuration)
        XCTAssertEqual(fade.keyPath, "opacity")
        XCTAssertEqual(fade.fromValue as? Double, hiddenOpacity)
        XCTAssertEqual(fade.toValue as? Double, visibleOpacity)
        XCTAssertEqual(root.opacity, Float(visibleOpacity))
        let rimFade = try XCTUnwrap(panel.borderLayer.animation(forKey: key) as? CABasicAnimation)
        XCTAssertEqual(rimFade.duration, chosenDuration)
        XCTAssertEqual(rimFade.keyPath, "rimOpacity")
        XCTAssertTrue(rimFade.isAdditive)
        XCTAssertEqual(rimFade.fromValue as? Double, hiddenOpacity - visibleOpacity)
        XCTAssertEqual(rimFade.toValue as? Double, .zero)
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        XCTAssertEqual(root.animationKeys(), [key])

        let other = token(windowId: entry.windowId + 1, pid: entry.pid)
        _ = WindowAdmissionTestSupport.track(other, in: entry.workspaceId, controller: controller)
        controller.axManager.confirmFrameWrite(for: other.windowId, frame: frame.offsetBy(dx: frame.width, dy: .zero))
        XCTAssertTrue(controller.workspaceManager.setManagedFocus(other, in: entry.workspaceId))
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        XCTAssertEqual(reconciler.appliedScene.border?.token, other)
        XCTAssertNil(root.animation(forKey: key))
        XCTAssertNil(panel.borderLayer.animation(forKey: key))
        XCTAssertEqual(recorder.layerPanels.count, 1)
    }

    @MainActor
    func testWorkspaceBorderFadeSurvivesOnlyItsPendingFocus() throws {
        let (controller, entry) = try reconcileFixture()
        let recorder = BorderOperationsRecorder()
        let reconciler = SurfaceReconciler(controller: controller, borderApplier: BorderSurfaceApplier(
            borderWindowOperations: recorder.operations(), cornerSampleProvider: { _ in nil }
        ))
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let root = try XCTUnwrap(panel.gradientStrokeLayer.superlayer)
        root.speed = .zero
        panel.borderLayer.speed = .zero

        let manager = controller.workspaceManager
        let firstRequest: UInt64 = 1
        let returnRequest = firstRequest + 1
        let tickRequest = returnRequest + 1
        let other = token(windowId: entry.windowId + 1, pid: entry.pid)
        _ = WindowAdmissionTestSupport.track(other, in: entry.workspaceId, controller: controller)
        controller.axManager.confirmFrameWrite(for: other.windowId, frame: frame.offsetBy(dx: frame.width, dy: .zero))
        controller.settings.workspaces.focusBorderFadeIn = true
        XCTAssertTrue(manager.beginManagedFocusRequest(other, in: entry.workspaceId, requestId: firstRequest))
        reconciler.fadeFocusBorder(afterSwitchTo: entry.workspaceId)
        XCTAssertNotEqual(reconciler.appliedScene.border?.token, other)

        XCTAssertTrue(manager.confirmManagedFocus(
            other, in: entry.workspaceId, activateWorkspaceOnMonitor: false, requestId: firstRequest
        ))
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        XCTAssertEqual(reconciler.appliedScene.border?.token, other)
        XCTAssertNotNil(root.animationKeys()?.first)

        XCTAssertTrue(manager.beginManagedFocusRequest(entry.token, in: entry.workspaceId, requestId: returnRequest))
        reconciler.fadeFocusBorder(afterSwitchTo: entry.workspaceId)
        reconciler.cancelWorkspaceBorderFade()
        XCTAssertTrue(manager.confirmManagedFocus(
            entry.token, in: entry.workspaceId, activateWorkspaceOnMonitor: false, requestId: returnRequest
        ))
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        XCTAssertEqual(reconciler.appliedScene.border?.token, entry.token)
        XCTAssertNil(root.animationKeys())

        XCTAssertTrue(manager.beginManagedFocusRequest(other, in: entry.workspaceId, requestId: tickRequest))
        reconciler.fadeFocusBorder(afterSwitchTo: entry.workspaceId)
        XCTAssertTrue(manager.confirmManagedFocus(
            other, in: entry.workspaceId, activateWorkspaceOnMonitor: false, requestId: tickRequest
        ))
        reconciler.reconcileAnimationTick()
        XCTAssertEqual(reconciler.appliedScene.border?.token, other)
        XCTAssertNil(root.animationKeys())
        reconciler.noteBorderChanged()
        reconciler.reconcileNow()
        XCTAssertEqual(reconciler.appliedScene.border?.token, other)
        XCTAssertNil(root.animationKeys())
    }

    @MainActor
    func testLayerBorderTranslationResizeScaleAndColorKeepOnePanel() throws {
        let recorder = BorderOperationsRecorder()
        recorder.backingScale = 1
        recorder.windowInfoProvider = { WindowServerInfo(id: $0, pid: 1234, level: 8, frame: .zero) }
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        defer { window.destroy() }
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let originalUpdateCount = panel.borderUpdateCount
        let translated = frame.offsetBy(dx: -4000, dy: 3000)
        XCTAssertTrue(window.update(frame: translated, targetToken: token()))
        XCTAssertEqual(panel.surfaceFrame, translated.insetBy(dx: -4, dy: -4))
        XCTAssertEqual(panel.borderUpdateCount, originalUpdateCount)
        XCTAssertEqual(recorder.windowInfoQueryCount, 0)
        XCTAssertTrue(panel.orders.isEmpty)
        XCTAssertEqual(panel.shows, 1)
        XCTAssertEqual(recorder.orderCalls.count, 1)
        XCTAssertEqual(recorder.orderCalls[0].level, 0)

        let resized = CGRect(x: 50, y: 80, width: 900, height: 700)
        XCTAssertTrue(window.update(frame: resized, targetToken: token()))
        XCTAssertEqual(panel.surfaceFrame, resized.insetBy(dx: -4, dy: -4))
        XCTAssertEqual(panel.borderLayer.bounds, CGRect(origin: .zero, size: resized.size))
        XCTAssertEqual(panel.borderUpdateCount, originalUpdateCount + 1)
        window.updateConfig(configBlue)
        XCTAssertTrue(window.update(frame: resized, targetToken: token()))
        XCTAssertEqual(panel.borderLayer.rimColor?.components, [0, 0, 1, 1])
        recorder.backingScale = 2
        window.invalidateScaleCache()
        XCTAssertTrue(window.update(frame: resized, targetToken: token()))
        XCTAssertEqual(panel.borderLayer.contentsScale, 2)
        let scaledUpdateCount = panel.borderUpdateCount
        let fractional = resized.offsetBy(dx: 0.5, dy: -0.5)
        XCTAssertTrue(window.update(frame: fractional, targetToken: token()))
        XCTAssertEqual(panel.surfaceFrame, fractional.insetBy(dx: -4, dy: -4).integral)
        XCTAssertEqual(
            panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
            fractional
        )
        XCTAssertEqual(panel.borderUpdateCount, scaledUpdateCount)
        XCTAssertEqual(recorder.layerPanels.count, 1)
        XCTAssertNil(panel.borderLayer.animationKeys())
    }

    @MainActor
    func testLayerBorderDirectOrderingRetargetsWithoutShowingAgain() throws {
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        defer { window.destroy() }
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        for offset in 1 ... 100 {
            XCTAssertTrue(window.update(frame: frame.offsetBy(dx: CGFloat(offset), dy: 0), targetToken: token()))
        }
        XCTAssertEqual(recorder.orderCalls.count, 1)
        XCTAssertEqual(panel.shows, 1)

        let next = token(windowId: 78)
        XCTAssertTrue(window.update(frame: frame, targetToken: next))
        XCTAssertTrue(window.update(frame: frame, targetToken: next, forceOrdering: true))
        window.reorder(relativeTo: next)
        XCTAssertEqual(recorder.orderCalls.map(\.targetWindowId), [77, 78, 78, 78])
        XCTAssertTrue(recorder.orderCalls.allSatisfy { $0.order == .below })
        XCTAssertEqual(panel.presentationEvents, ["show", "order", "order", "order", "order"])
        XCTAssertEqual(panel.shows, 1)
        XCTAssertTrue(panel.orders.isEmpty)

        window.hide()
        window.reorder(relativeTo: next)
        XCTAssertEqual(panel.shows, 1)
        XCTAssertEqual(panel.hides, 0)
        XCTAssertEqual(Array(panel.presentationEvents.suffix(3)), ["order", "order", "order"])
        XCTAssertEqual(Array(recorder.orderCalls.suffix(3).map(\.order)), [.out, .below, .below])
        XCTAssertEqual(Array(recorder.orderCalls.suffix(3).map(\.targetWindowId)), [0, 78, 78])
        XCTAssertTrue(recorder.orderCalls.suffix(3).allSatisfy {
            $0.windowId == UInt32(panel.windowNumber)
        })
        window.destroy()
        XCTAssertEqual(panel.closes, 1)
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        let recreated = try XCTUnwrap(recorder.layerPanels.last)
        XCTAssertFalse(recreated === panel)
        XCTAssertEqual(recreated.presentationEvents, ["show", "order"])
        XCTAssertEqual(recorder.orderCalls.last?.windowId, UInt32(recreated.windowNumber))
        XCTAssertEqual(recorder.orderCalls.last?.targetWindowId, 77)
    }

    @MainActor
    func testLayerBorderDeferredLevelUsesDirectOrderWithoutAnotherShow() async throws {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredLevelProbe()
        let window = BorderWindow(config: configRed, operations: probe.operations(recorder))
        defer { window.destroy() }
        let started = expectation(description: "level query started")
        probe.onRequest = { started.fulfill() }
        let resolved = expectation(description: "level query resolved")
        window.onWindowLevelResolved = { resolved.fulfill() }
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        await fulfillment(of: [started], timeout: failureBound)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let latestFrame = frame.offsetBy(dx: 120, dy: 0)
        XCTAssertTrue(window.update(frame: latestFrame, targetToken: token()))
        XCTAssertEqual(recorder.orderCalls.map(\.level), [0])
        probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 8, frame: .zero))
        await fulfillment(of: [resolved], timeout: failureBound)
        XCTAssertTrue(window.update(frame: latestFrame, targetToken: token()))
        XCTAssertEqual(recorder.orderCalls.map(\.level), [0, 8])
        XCTAssertEqual(panel.shows, 1)
        XCTAssertEqual(panel.presentationEvents, ["show", "order", "order"])
        XCTAssertTrue(panel.orders.isEmpty)
        XCTAssertEqual(probe.requests, [77])
        XCTAssertEqual(panel.surfaceFrame, latestFrame.insetBy(dx: -4, dy: -4).integral)
        XCTAssertTrue(window.update(frame: latestFrame, targetToken: token()))
        XCTAssertEqual(recorder.orderCalls.count, 2)
    }

    @MainActor
    func testNativeBorderPreservesFractionalWidthAndIndependentCornerGeometry() throws {
        let target = CGRect(x: 10, y: 20, width: 100, height: 80)
        let radii = WindowCornerRadii(topLeft: 22, topRight: 0, bottomLeft: 3, bottomRight: 11)
        let config = BorderConfig(enabled: true, width: 4.5, color: configRed.color)
        for scale: CGFloat in [1, 2] {
            let recorder = BorderOperationsRecorder()
            recorder.backingScale = scale
            let window = BorderWindow(config: config, operations: recorder.operations())
            defer { window.destroy() }
            XCTAssertTrue(window.update(frame: target, targetToken: token(), cornerRadii: radii))
            let panel = try XCTUnwrap(recorder.layerPanels.first)
            let geometry = config.resolvedGeometry(for: target, scale: scale)
            XCTAssertEqual(panel.borderLayer.rimWidth, Double(geometry.width))
            XCTAssertEqual(panel.renderedCornerRadii, radii)
            XCTAssertEqual(panel.borderLayer.cornerRadii.topLeft.height, 22)
            XCTAssertEqual(panel.borderLayer.cornerRadii.topRight.height, 0)
            XCTAssertEqual(panel.borderLayer.cornerRadii.bottomRight.height, 11)
            XCTAssertEqual(panel.borderLayer.cornerRadii.bottomLeft.height, 3)
            XCTAssertEqual(panel.borderLayer.contentsScale, scale)
            XCTAssertEqual(panel.borderLayer.rimColor?.components, [1, 0, 0, 1])
            XCTAssertNil(panel.borderLayer.backgroundColor)
            XCTAssertNil(panel.borderLayer.contents)
            XCTAssertEqual(panel.surfaceFrame, geometry.surfaceFrame.integral)
            XCTAssertEqual(
                panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                geometry.targetFrame
            )
        }
    }

    @MainActor
    func testNativeRimPreservesRGBAAndSquareCornersWithoutAnAdditionalStroke() throws {
        let recorder = BorderOperationsRecorder()
        let colors = [
            SettingsColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 0.375),
            SettingsColor(red: 0.875, green: 0.25, blue: 0.5, alpha: 0.625)
        ]
        let window = BorderWindow(
            config: BorderConfig(enabled: true, width: 4, color: colors[0]),
            operations: recorder.operations()
        )
        defer { window.destroy() }

        for color in colors {
            window.updateConfig(BorderConfig(enabled: true, width: 4, color: color))
            XCTAssertTrue(window.update(frame: frame, targetToken: token(), cornerRadii: .zero))
            let panel = try XCTUnwrap(recorder.layerPanels.first)
            XCTAssertEqual(
                panel.borderLayer.rimColor?.components,
                [CGFloat(color.red), CGFloat(color.green), CGFloat(color.blue), CGFloat(color.alpha)]
            )
            XCTAssertEqual(panel.borderLayer.rimOpacity, 1)
            XCTAssertEqual(panel.borderLayer.rimWidth, 4)
            XCTAssertEqual(panel.borderLayer.borderWidth, 0)
            XCTAssertEqual(panel.renderedCornerRadii, .zero)
            XCTAssertNil(panel.borderLayer.backgroundColor)
            XCTAssertNil(panel.borderLayer.mask)
            XCTAssertFalse(panel.borderLayer.masksToBounds)
            XCTAssertNil(panel.borderLayer.animationKeys())
        }
        XCTAssertEqual(recorder.layerPanels.count, 1)
        XCTAssertEqual(recorder.layerPanels.first?.borderUpdateCount, 2)
    }

    @MainActor
    func testNativeRimFractionalTranslationsKeepTargetAlignedWithoutRedraw() throws {
        let config = BorderConfig(enabled: true, width: 4.5, color: configRed.color)
        let target = CGRect(x: 10, y: 20, width: 100.5, height: 80.5)
        for scale: CGFloat in [1, 2] {
            let recorder = BorderOperationsRecorder()
            recorder.backingScale = scale
            let window = BorderWindow(config: config, operations: recorder.operations())
            defer { window.destroy() }
            XCTAssertTrue(window.update(frame: target, targetToken: token()))
            let panel = try XCTUnwrap(recorder.layerPanels.first)
            let updateCount = panel.borderUpdateCount
            let orderCount = recorder.orderCalls.count
            let scaleQueries = recorder.backingScaleQueryCount
            let levelQueries = recorder.windowInfoQueryCount

            for offset: CGFloat in [0, 0.5, -0.5, 13.5] {
                let translated = target.offsetBy(dx: offset, dy: -offset)
                let geometry = config.resolvedGeometry(for: translated, scale: scale)
                XCTAssertTrue(window.update(frame: translated, targetToken: token()))
                XCTAssertEqual(panel.surfaceFrame, geometry.surfaceFrame.integral)
                XCTAssertEqual(panel.borderLayer.bounds, CGRect(origin: .zero, size: geometry.targetFrame.size))
                XCTAssertEqual(
                    panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                    geometry.targetFrame
                )
                XCTAssertEqual(panel.borderLayer.rimWidth, Double(geometry.width))
                XCTAssertEqual(panel.borderUpdateCount, updateCount)
            }
            XCTAssertEqual(recorder.layerPanels.count, 1)
            XCTAssertEqual(recorder.orderCalls.count, orderCount)
            XCTAssertEqual(recorder.backingScaleQueryCount, scaleQueries)
            XCTAssertEqual(recorder.windowInfoQueryCount, levelQueries)
        }
    }

    @MainActor
    func testGradientAndGlowFractionalTranslationsReuseAlignedPaths() throws {
        let config = BorderConfig(
            enabled: true, width: 4.5, color: configRed.color,
            gradient: BorderGradient(
                enabled: true, start: configRed.color, end: configRed.color, direction: .topLeftToBottomRight
            ),
            glow: BorderGlow(enabled: true, radius: 8, opacity: 0.6)
        )
        let recorder = BorderOperationsRecorder()
        recorder.backingScale = 2
        let window = BorderWindow(config: config, operations: recorder.operations())
        defer { window.destroy() }
        let target = CGRect(x: 10, y: 20, width: 100.5, height: 80.5)
        XCTAssertTrue(window.update(frame: target, targetToken: token()))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let gradientPath = try XCTUnwrap(panel.gradientRingMaskLayer.path)
        let bands = try XCTUnwrap(panel.glowMaskLayer.sublayers)
        let bandPaths = try bands.map { try XCTUnwrap(($0 as? CAShapeLayer)?.path) }
        let redraws = panel.borderUpdateCount
        let orders = recorder.orderCalls.count
        let levels = recorder.windowInfoQueryCount
        let scales = recorder.backingScaleQueryCount
        for offset: CGFloat in [0, 0.5, -0.5, 13.5, 14] {
            let translated = target.offsetBy(dx: offset, dy: -offset)
            let geometry = config.resolvedGeometry(for: translated, scale: 2)
            XCTAssertTrue(window.update(frame: translated, targetToken: token()))
            for layer in [panel.gradientStrokeLayer, panel.glowColorLayer] {
                let localTarget = layer.convert(geometry.localized().targetFrame, to: nil)
                XCTAssertEqual(
                    localTarget.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                    geometry.targetFrame
                )
            }
            XCTAssertTrue(panel.gradientRingMaskLayer.path === gradientPath)
            for (index, band) in bands.enumerated() {
                XCTAssertTrue(panel.glowMaskLayer.sublayers?[index] === band)
                XCTAssertTrue((band as? CAShapeLayer)?.path === bandPaths[index])
            }
            XCTAssertEqual(panel.borderUpdateCount, redraws)
        }
        XCTAssertEqual(recorder.layerPanels.count, 1)
        XCTAssertEqual(recorder.orderCalls.count, orders)
        XCTAssertEqual(recorder.windowInfoQueryCount, levels)
        XCTAssertEqual(recorder.backingScaleQueryCount, scales)
    }

    @MainActor
    func testControllerCachesBorderAppearanceAndRefreshesAfterAppearanceChanges() {
        let app = NSApplication.shared
        let originalAppearance = app.appearance
        defer { app.appearance = originalAppearance }
        app.appearance = NSAppearance(named: .aqua)
        let controller = WindowAdmissionTestSupport.controller(prefix: "BorderAppearanceCache")
        XCTAssertFalse(controller.borderUsesDarkAppearance)
        let lightColor = controller.settings.borders.color
        let darkColor = SettingsColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1)
        controller.settings.borders.darkColor = darkColor
        app.appearance = NSAppearance(named: .darkAqua)
        XCTAssertEqual(WorldView(controller: controller).borderConfig.color, lightColor)
        controller.refreshBorderAppearance()
        XCTAssertEqual(WorldView(controller: controller).borderConfig.color, darkColor)
        app.appearance = NSAppearance(named: .aqua)
        controller.applyCurrentAppearance()
        XCTAssertFalse(controller.borderUsesDarkAppearance)
        XCTAssertEqual(WorldView(controller: controller).borderConfig.color, lightColor)
        app.appearance = NSAppearance(named: .darkAqua)
        controller.applyCurrentAppearance()
        XCTAssertTrue(controller.borderUsesDarkAppearance)
        XCTAssertEqual(WorldView(controller: controller).borderConfig.color, darkColor)
    }

    @MainActor
    func testExteriorBorderExpandsSurfaceAndLeavesFillTransparent() throws {
        let recorder = BorderOperationsRecorder()
        recorder.backingScale = 1
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        defer { window.destroy() }
        let target = CGRect(x: 10, y: 20, width: 100, height: 80)

        XCTAssertTrue(window.update(frame: target, targetToken: token(windowId: 55)))
        let panel = try XCTUnwrap(recorder.layerPanels.first)

        XCTAssertEqual(window.targetFrameOnScreen, target)
        XCTAssertEqual(window.frameOnScreen, CGRect(x: 6, y: 16, width: 108, height: 88))
        XCTAssertEqual(panel.borderLayer.bounds, CGRect(x: 0, y: 0, width: 100, height: 80))
        XCTAssertEqual(panel.borderLayer.rimWidth, 4)
        XCTAssertEqual(panel.renderedCornerRadii, WindowCornerRadii.systemDefault)
        XCTAssertNil(panel.borderLayer.backgroundColor)
        XCTAssertNil(panel.borderLayer.contents)
        XCTAssertNil(panel.borderLayer.mask)
        XCTAssertFalse(panel.borderLayer.isOpaque)
    }

    @MainActor
    func testFractionalWidthUsesTheSamePhysicalPixelClearanceForSurfaceAndDrawing() throws {
        let recorder = BorderOperationsRecorder()
        recorder.backingScale = 1
        let config = BorderConfig(
            enabled: true,
            width: 4.5,
            color: SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
        )
        let window = BorderWindow(config: config, operations: recorder.operations())
        defer { window.destroy() }
        let target = CGRect(x: 10, y: 20, width: 100, height: 80)

        XCTAssertTrue(window.update(frame: target, targetToken: token(windowId: 55)))
        let panel = try XCTUnwrap(recorder.layerPanels.first)

        XCTAssertEqual(config.resolvedGeometry(for: target, scale: 1).width, 5)
        XCTAssertEqual(window.targetFrameOnScreen, target)
        XCTAssertEqual(window.frameOnScreen, CGRect(x: 5, y: 15, width: 110, height: 90))
        XCTAssertEqual(panel.borderLayer.bounds, CGRect(x: 0, y: 0, width: 100, height: 80))
        XCTAssertEqual(panel.borderLayer.rimWidth, 5)
        XCTAssertEqual(panel.renderedCornerRadii, WindowCornerRadii.systemDefault)
    }

    @MainActor
    func testScaleInvalidationBypassesApplierEqualityAndReconfiguresExistingSurface() {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder) { _ in
            self.sample(WindowCornerRadii(uniform: 9))
        }
        defer { applier.cleanup() }

        _ = applier.apply(desired(configRed), forceOrdering: false)
        let scaleQueries = recorder.backingScaleQueryCount
        recorder.backingScale = 1
        let creationCount = recorder.layerPanels.count

        applier.invalidateDisplayScale()
        _ = applier.apply(desired(configRed), forceOrdering: false)

        XCTAssertEqual(recorder.backingScaleQueryCount, scaleQueries + 1)
        XCTAssertEqual(recorder.layerPanels.first?.borderLayer.contentsScale, 1)
        XCTAssertEqual(recorder.layerPanels.count, creationCount)
    }

    @MainActor
    func testWidthChangesReshapeExistingSurfaceWithoutChangingTargetOrRadii() throws {
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        defer { window.destroy() }
        let target = token(windowId: 55)

        _ = window.update(frame: frame, targetToken: target)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let originalCorners = panel.renderedCornerRadii
        let originalBounds = panel.borderLayer.bounds
        for width: CGFloat in [8, 1] {
            window.updateConfig(BorderConfig(enabled: true, width: width, color: configRed.color))
            XCTAssertTrue(window.update(frame: frame, targetToken: target))

            XCTAssertEqual(window.targetFrameOnScreen, frame)
            XCTAssertEqual(window.frameOnScreen, frame.insetBy(dx: -width, dy: -width))
            XCTAssertEqual(panel.surfaceFrame, frame.insetBy(dx: -width, dy: -width).integral)
            XCTAssertEqual(panel.borderLayer.bounds, originalBounds)
            XCTAssertEqual(panel.borderLayer.rimWidth, Double(width))
            XCTAssertEqual(panel.renderedCornerRadii, originalCorners)
            XCTAssertEqual(
                panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                frame
            )
        }
        XCTAssertEqual(recorder.layerPanels.count, 1)
    }

    @MainActor
    func testGradientAndGlowOnlyConfigChangesRedrawWithoutResize() throws {
        let baseConfig = BorderConfig(
            enabled: true,
            width: 4,
            color: configRed.color,
            glow: BorderGlow(enabled: true, radius: 8, opacity: 0)
        )
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: baseConfig, operations: recorder.operations())
        defer { window.destroy() }
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        XCTAssertTrue(panel.gradientStrokeLayer.isHidden)
        XCTAssertTrue(panel.glowColorLayer.isHidden)
        XCTAssertEqual(panel.borderUpdateCount, 1)

        var gradientConfig = baseConfig
        gradientConfig.gradient = BorderGradient(
            enabled: true,
            start: configRed.color,
            end: SettingsColor(red: 0, green: 0, blue: 1, alpha: 1),
            direction: .topLeftToBottomRight
        )
        window.updateConfig(gradientConfig)
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        XCTAssertFalse(panel.gradientStrokeLayer.isHidden)
        XCTAssertEqual(panel.borderUpdateCount, 2)

        var glowConfig = gradientConfig
        glowConfig.glow = BorderGlow(enabled: true, radius: 8, opacity: 0.6)
        window.updateConfig(glowConfig)
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        XCTAssertFalse(panel.glowColorLayer.isHidden)
        XCTAssertEqual(panel.borderUpdateCount, 3)

        var glowColorConfig = glowConfig
        glowColorConfig.glow?.color = SettingsColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        window.updateConfig(glowColorConfig)
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        XCTAssertEqual(panel.borderUpdateCount, 4)

        window.updateConfig(glowColorConfig)
        XCTAssertTrue(window.update(frame: frame, targetToken: token()))
        XCTAssertEqual(panel.borderUpdateCount, 4)
    }

    @MainActor
    func testFiveHundredSameDisplayTranslationsAvoidLevelAndScaleQueriesReshapesAndRedraws() {
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        let target = token(windowId: 55)

        _ = window.update(frame: frame, targetToken: target)
        let queryCount = recorder.windowInfoQueryCount
        let backingScaleQueryCount = recorder.backingScaleQueryCount
        let originalCorners = recorder.layerPanels.first?.renderedCornerRadii
        let creationCount = recorder.layerPanels.count
        let orderCount = recorder.orderCalls.count
        let updateCount = recorder.layerPanels.first?.borderUpdateCount

        for offset in 1 ... 500 {
            _ = window.update(
                frame: frame.offsetBy(dx: CGFloat(offset), dy: CGFloat(offset % 20)),
                targetToken: target
            )
        }

        XCTAssertEqual(recorder.windowInfoQueryCount, queryCount)
        XCTAssertEqual(recorder.backingScaleQueryCount, backingScaleQueryCount)
        XCTAssertEqual(recorder.layerPanels.first?.renderedCornerRadii, originalCorners)
        XCTAssertEqual(recorder.layerPanels.first?.borderUpdateCount, updateCount)
        XCTAssertEqual(recorder.layerPanels.count, creationCount)
        XCTAssertEqual(recorder.orderCalls.count, orderCount)
        XCTAssertEqual(
            recorder.layerPanels.first?.surfaceFrame,
            frame.offsetBy(dx: 500, dy: 0).insetBy(dx: -4, dy: -4).integral
        )
        if let panel = recorder.layerPanels.first {
            XCTAssertEqual(
                panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                frame.offsetBy(dx: 500, dy: 0)
            )
        }
    }

    @MainActor
    func testOneHundredResizesReusePanelAndUpdateLayerGeometry() {
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        let target = token(windowId: 55)

        _ = window.update(frame: frame, targetToken: target)
        let originalUpdateCount = recorder.layerPanels.first?.borderUpdateCount ?? 0
        let creationCount = recorder.layerPanels.count

        for delta in 1 ... 100 {
            _ = window.update(
                frame: CGRect(
                    origin: frame.origin,
                    size: CGSize(width: frame.width + CGFloat(delta), height: frame.height)
                ),
                targetToken: target
            )
        }

        XCTAssertEqual(recorder.layerPanels.first?.borderUpdateCount, originalUpdateCount + 100)
        XCTAssertEqual(
            recorder.layerPanels.first?.borderLayer.bounds.size,
            CGSize(width: frame.width + 100, height: frame.height)
        )
        XCTAssertEqual(recorder.layerPanels.count, creationCount)
    }

    @MainActor
    func testChangingFractionalCornerRadiiRedraws() {
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        let target = CGRect(x: 0, y: 0, width: 100, height: 80)

        _ = window.update(
            frame: target,
            targetToken: token(windowId: 55),
            cornerRadii: WindowCornerRadii(uniform: 9)
        )
        let cornersAfterFirst = recorder.layerPanels.first?.renderedCornerRadii

        _ = window.update(
            frame: target,
            targetToken: token(windowId: 55),
            cornerRadii: WindowCornerRadii(topLeft: 11.5, topRight: 9, bottomLeft: 8.5, bottomRight: 7)
        )
        XCTAssertNotEqual(recorder.layerPanels.first?.renderedCornerRadii, cornersAfterFirst)
        XCTAssertEqual(
            recorder.layerPanels.first?.renderedCornerRadii,
            WindowCornerRadii(topLeft: 11.5, topRight: 9, bottomLeft: 8.5, bottomRight: 7)
        )
    }

    @MainActor
    func testDeinitClosesLayerPanel() throws {
        let recorder = BorderOperationsRecorder()
        var window: BorderWindow? = BorderWindow(config: configRed, operations: recorder.operations())
        XCTAssertTrue(window?.update(frame: frame, targetToken: token()) == true)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        window = nil
        XCTAssertEqual(panel.closes, 1)
    }

    @MainActor
    func testReturningFocusKeepsCachedNativeCornersWhileRefreshing() async throws {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredCornerProbe()
        let applier = probe.applier(recorder)
        defer { applier.cleanup() }
        for (windowId, radius) in [(77, 24.0), (78, 12.0)] {
            let requested = expectation(description: "corners requested for \(windowId)")
            probe.onRequest = { requested.fulfill() }
            _ = applier.apply(desired(configRed, token: token(windowId: windowId)), forceOrdering: false)
            await fulfillment(of: [requested], timeout: failureBound)
            let resolved = expectation(description: "corners resolved for \(windowId)")
            applier.onCornerSampleResolved = { resolved.fulfill() }
            probe.complete(sample(WindowCornerRadii(uniform: radius)))
            await fulfillment(of: [resolved], timeout: failureBound)
        }
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        for (windowId, radius) in [(77, 24.0), (78, 12.0), (77, 26.0)] {
            let requested = expectation(description: "refresh corners for \(windowId)")
            probe.onRequest = { requested.fulfill() }
            _ = applier.apply(desired(configRed, token: token(windowId: windowId)), forceOrdering: false)
            XCTAssertEqual(panel.renderedCornerRadii, WindowCornerRadii(uniform: radius))
            XCTAssertEqual(panel.borderLayer.rimOpacity, 1)
            XCTAssertTrue(panel.gradientStrokeLayer.isHidden)
            await fulfillment(of: [requested], timeout: failureBound)
            let resolved = expectation(description: "updated corners for \(windowId)")
            applier.onCornerSampleResolved = { resolved.fulfill() }
            probe.complete(sample(WindowCornerRadii(uniform: radius + 2)))
            await fulfillment(of: [resolved], timeout: failureBound)
            _ = applier.apply(desired(configRed, token: token(windowId: windowId)), forceOrdering: false)
            XCTAssertEqual(panel.renderedCornerRadii, WindowCornerRadii(uniform: radius + 2))
        }
        XCTAssertEqual(probe.requests.count, 5)
    }

    @MainActor
    func testSettledBorderStaysUnderTheTargetUnlessAboveWindowsIsOn() async throws {
        for aboveWindows in [false, true] {
            var config = configRed
            config.aboveWindows = aboveWindows
            let applier = try await settledApplier(config)
            defer { applier.applier.cleanup() }
            let target = UInt32(token().windowId)
            XCTAssertEqual(applier.recorder.orderCalls.last?.order, aboveWindows ? .above : .below)
            XCTAssertEqual(applier.applier.ringWindowId(orderedAbove: target) != nil, aboveWindows)
        }
    }

    @MainActor
    func testTurningAboveWindowsOffMovesTheSettledBorderUnderTheTarget() async throws {
        let applier = try await settledApplier(configRed)
        defer { applier.applier.cleanup() }
        let target = UInt32(token().windowId)
        XCTAssertNotNil(applier.applier.ringWindowId(orderedAbove: target))
        var below = configRed
        below.aboveWindows = false
        _ = applier.applier.apply(desired(below), forceOrdering: false)
        XCTAssertEqual(applier.recorder.orderCalls.last?.order, .below)
        XCTAssertNil(applier.applier.ringWindowId(orderedAbove: target))
    }

    @MainActor
    private func settledApplier(
        _ config: BorderConfig
    ) async throws -> (applier: BorderSurfaceApplier, recorder: BorderOperationsRecorder) {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredCornerProbe()
        let applier = probe.applier(recorder)
        let started = expectation(description: "corner query")
        probe.onRequest = { started.fulfill() }
        _ = applier.apply(desired(config), forceOrdering: false)
        await fulfillment(of: [started], timeout: failureBound)
        let resolved = expectation(description: "corner sample")
        applier.onCornerSampleResolved = { resolved.fulfill() }
        probe.complete(sample(WindowCornerRadii(uniform: 20)))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = applier.apply(desired(config), forceOrdering: false)
        return (applier, recorder)
    }

    @MainActor
    func testDeferredCornersDoNotInheritAnotherTargetsCache() async throws {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredCornerProbe()
        let applier = probe.applier(recorder)
        defer { applier.cleanup() }
        let started = expectation(description: "first target query")
        probe.onRequest = { started.fulfill() }
        _ = applier.apply(desired(configRed), forceOrdering: false)
        await fulfillment(of: [started], timeout: failureBound)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let fallback = panel.renderedCornerRadii
        let resolved = expectation(description: "first target cache")
        applier.onCornerSampleResolved = { resolved.fulfill() }
        probe.complete(sample(WindowCornerRadii(uniform: 20)))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = applier.apply(desired(configRed), forceOrdering: false)
        XCTAssertNotEqual(panel.renderedCornerRadii, fallback)
        _ = applier.apply(
            desired(configRed, token: token(windowId: 78)),
            forceOrdering: false, refreshCornerRadii: false
        )
        XCTAssertEqual(panel.renderedCornerRadii, fallback)
        XCTAssertEqual(probe.requests, [token()])
    }

    @MainActor
    func testDeferredCornersRearmExhaustedRetryAfterSettledSizeChangeOrHide() async throws {
        for hide in [false, true] {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredCornerProbe()
            let applier = probe.applier(recorder)
            defer { applier.cleanup() }
            for _ in 0 ..< 2 {
                let started = expectation(description: "query")
                probe.onRequest = { started.fulfill() }
                var resolvedCount = 0
                applier.onCornerSampleResolved = { resolvedCount += 1 }
                _ = applier.apply(desired(configRed), forceOrdering: false)
                await fulfillment(of: [started], timeout: failureBound)
                let query = try XCTUnwrap(applier.cornerQueryTask)
                probe.complete(nil)
                await query.value
                XCTAssertEqual(resolvedCount, 1)
            }
            if hide { _ = applier.apply(nil, forceOrdering: false) }
            let newFrame = hide ? frame : frame.insetBy(dx: -20, dy: 0)
            let started = expectation(description: "new geometry rearms query")
            probe.onRequest = { started.fulfill() }
            _ = applier.apply(desired(configRed, frame: newFrame), forceOrdering: false)
            await fulfillment(of: [started], timeout: failureBound)
            let resolved = expectation(description: "new geometry accepted")
            applier.onCornerSampleResolved = { resolved.fulfill() }
            probe.complete(sample(WindowCornerRadii(uniform: 12), size: newFrame.size))
            await fulfillment(of: [resolved], timeout: failureBound)
            _ = applier.apply(desired(configRed, frame: newFrame), forceOrdering: false)
            XCTAssertEqual(probe.requests.count, 3)
        }
    }

    @MainActor
    func testDeferredCornersKeepMovingAndReconcileCurrentGeometry() async throws {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredCornerProbe()
        let applier = probe.applier(recorder)
        defer { applier.cleanup() }
        let started = expectation(description: "corner query started")
        probe.onRequest = { started.fulfill() }
        let resolved = expectation(description: "corners resolved")
        applier.onCornerSampleResolved = { resolved.fulfill() }
        XCTAssertTrue(applier.apply(desired(configRed), forceOrdering: false).didApply)
        await fulfillment(of: [started], timeout: failureBound)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let fallbackCorners = panel.renderedCornerRadii
        var latest = frame
        for offset in 1 ... 500 {
            latest = frame.offsetBy(dx: CGFloat(offset), dy: 0)
            let outcome = applier.apply(
                desired(configRed, frame: latest), forceOrdering: false, refreshCornerRadii: offset % 2 == 0
            )
            XCTAssertTrue(outcome.didApply)
        }
        XCTAssertEqual(probe.requests, [token()])
        XCTAssertEqual(panel.surfaceFrame, latest.insetBy(dx: -4, dy: -4).integral)
        XCTAssertEqual(panel.renderedCornerRadii, fallbackCorners)
        XCTAssertEqual(recorder.orderCalls.last?.order, .below)
        let target = UInt32(token().windowId)
        XCTAssertNil(applier.ringWindowId(orderedAbove: target))
        probe.complete(sample(WindowCornerRadii(uniform: 20)))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = applier.apply(desired(configRed, frame: latest), forceOrdering: false)
        XCTAssertNotEqual(panel.renderedCornerRadii, fallbackCorners)
        XCTAssertEqual(panel.surfaceFrame, latest.insetBy(dx: -4, dy: -4).integral)
        XCTAssertEqual(recorder.orderCalls.last?.targetWindowId, 77)
        XCTAssertEqual(recorder.orderCalls.last?.order, .above)
        XCTAssertEqual(probe.requests, [token()])
        XCTAssertEqual(applier.ringWindowId(orderedAbove: target), recorder.orderCalls.last?.windowId)
        XCTAssertNil(applier.ringWindowId(orderedAbove: target + 1))
        _ = applier.apply(nil, forceOrdering: false)
        XCTAssertNil(applier.ringWindowId(orderedAbove: target))
    }

    @MainActor
    func testDeferredCornersRejectTokenAndSizeABAAndCoalesceLatestRequest() async throws {
        for changeSize in [false, true] {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredCornerProbe()
            let applier = probe.applier(recorder)
            defer { applier.cleanup() }
            let first = expectation(description: "first query")
            probe.onRequest = { first.fulfill() }
            _ = applier.apply(desired(configRed), forceOrdering: false)
            await fulfillment(of: [first], timeout: failureBound)
            let panel = try XCTUnwrap(recorder.layerPanels.first)
            _ = applier.apply(desired(
                configRed,
                token: changeSize ? token() : token(windowId: 78),
                frame: changeSize ? frame.insetBy(dx: -10, dy: 0) : frame
            ), forceOrdering: false)
            _ = applier.apply(desired(configRed), forceOrdering: false)
            let fallbackCorners = panel.renderedCornerRadii
            let newest = expectation(description: "latest query")
            probe.onRequest = { newest.fulfill() }
            var resolvedCount = 0
            applier.onCornerSampleResolved = { resolvedCount += 1 }
            probe.complete(sample(WindowCornerRadii(uniform: 30)))
            await fulfillment(of: [newest], timeout: failureBound)
            XCTAssertEqual(resolvedCount, 0)
            XCTAssertEqual(panel.renderedCornerRadii, fallbackCorners)
            XCTAssertEqual(probe.requests, [token(), token()])
            let resolved = expectation(description: "current sample")
            applier.onCornerSampleResolved = { resolved.fulfill() }
            probe.complete(sample(WindowCornerRadii(uniform: 15)))
            await fulfillment(of: [resolved], timeout: failureBound)
            _ = applier.apply(desired(configRed), forceOrdering: false)
            XCTAssertNotEqual(panel.renderedCornerRadii, fallbackCorners)
        }
    }

    @MainActor
    func testDeferredCornersLifecycleInvalidationRejectsEnteredRead() async throws {
        for invalidation in 0 ..< 3 {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredCornerProbe()
            let applier = probe.applier(recorder)
            defer { applier.cleanup() }
            let first = expectation(description: "old lifetime")
            probe.onRequest = { first.fulfill() }
            _ = applier.apply(desired(configRed), forceOrdering: false)
            await fulfillment(of: [first], timeout: failureBound)
            switch invalidation {
            case 0: _ = applier.apply(nil, forceOrdering: false)
            case 1: applier.cleanup()
            default: applier.invalidateDisplayScale()
            }
            _ = applier.apply(desired(configRed), forceOrdering: false)
            let latest = expectation(description: "new lifetime")
            probe.onRequest = { latest.fulfill() }
            var notifications = 0
            applier.onCornerSampleResolved = { notifications += 1 }
            probe.complete(sample(WindowCornerRadii(uniform: 30)))
            await fulfillment(of: [latest], timeout: failureBound)
            XCTAssertEqual(notifications, 0)
            XCTAssertEqual(probe.requests, [token(), token()])
            let resolved = expectation(description: "current lifetime")
            applier.onCornerSampleResolved = { resolved.fulfill() }
            probe.complete(sample(WindowCornerRadii(uniform: 15)))
            await fulfillment(of: [resolved], timeout: failureBound)
            _ = applier.apply(desired(configRed), forceOrdering: false)
            XCTAssertEqual(recorder.layerPanels.count, invalidation == 1 ? 2 : 1)
        }
    }

    @MainActor
    func testDeferredCornersDoNotRestartWhileHiddenOrAnimating() async throws {
        for hide in [false, true] {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredCornerProbe()
            let applier = probe.applier(recorder)
            defer { applier.cleanup() }
            let first = expectation(description: "entered read")
            probe.onRequest = { first.fulfill() }
            _ = applier.apply(desired(configRed), forceOrdering: false)
            await fulfillment(of: [first], timeout: failureBound)
            let query = try XCTUnwrap(applier.cornerQueryTask)
            if hide {
                _ = applier.apply(nil, forceOrdering: false)
            } else {
                _ = applier.apply(
                    desired(configRed, frame: frame.insetBy(dx: -20, dy: 0)),
                    forceOrdering: false, refreshCornerRadii: false
                )
            }
            probe.onRequest = { XCTFail("Hidden or animating borders must not restart the query") }
            var resolvedCount = 0
            applier.onCornerSampleResolved = { resolvedCount += 1 }
            probe.complete(nil)
            await query.value
            XCTAssertNil(applier.cornerQueryTask)
            XCTAssertEqual(resolvedCount, 0)
            XCTAssertEqual(probe.requests.count, 1)
            let settled = expectation(description: "settled query")
            probe.onRequest = { settled.fulfill() }
            _ = applier.apply(desired(configRed), forceOrdering: false)
            await fulfillment(of: [settled], timeout: failureBound)
            let accepted = expectation(description: "stale failure did not spend current retry")
            applier.onCornerSampleResolved = { accepted.fulfill() }
            probe.complete(nil)
            await fulfillment(of: [accepted], timeout: failureBound)
        }
    }

    @MainActor
    func testDeferredCornersActualFailuresExhaustOnlyOneRetry() async throws {
        for invalid in [
            nil,
            sample(WindowCornerRadii(uniform: 20), size: CGSize(width: 400, height: 150)),
            sample(WindowCornerRadii(uniform: 20), size: .zero)
        ] {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredCornerProbe()
            let applier = probe.applier(recorder)
            defer { applier.cleanup() }
            for attempt in 0 ..< 2 {
                let started = expectation(description: "query \(attempt)")
                probe.onRequest = { started.fulfill() }
                var resolvedCount = 0
                applier.onCornerSampleResolved = { resolvedCount += 1 }
                _ = applier.apply(desired(configRed), forceOrdering: false)
                await fulfillment(of: [started], timeout: failureBound)
                for _ in 0 ..< 50 {
                    XCTAssertTrue(applier.apply(desired(configRed), forceOrdering: false).didApply)
                }
                let query = try XCTUnwrap(applier.cornerQueryTask)
                probe.complete(invalid)
                await query.value
                XCTAssertEqual(resolvedCount, 1)
                XCTAssertEqual(recorder.orderCalls.last?.order, .below)
            }
            probe.onRequest = { XCTFail("Exhausted corner query budget must not restart the query") }
            XCTAssertTrue(applier.apply(desired(configRed), forceOrdering: false).didApply)
            XCTAssertEqual(recorder.orderCalls.last?.order, .above)
            _ = applier.apply(
                desired(configRed, frame: frame.insetBy(dx: -10, dy: 0)),
                forceOrdering: false, refreshCornerRadii: false
            )
            for _ in 0 ..< 50 {
                XCTAssertTrue(applier.apply(desired(configRed), forceOrdering: false).didApply)
            }
            XCTAssertNil(applier.cornerQueryTask)
            XCTAssertEqual(probe.requests.count, 2)
        }
    }

    @MainActor
    func testDeferredCornersReuseCacheUntilCurrentSizeIsAccepted() async throws {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredCornerProbe()
        let applier = probe.applier(recorder)
        defer { applier.cleanup() }
        let first = expectation(description: "initial query")
        probe.onRequest = { first.fulfill() }
        _ = applier.apply(desired(configRed), forceOrdering: false)
        await fulfillment(of: [first], timeout: failureBound)
        let resolved = expectation(description: "initial corners")
        applier.onCornerSampleResolved = { resolved.fulfill() }
        probe.complete(sample(WindowCornerRadii(uniform: 20)))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = applier.apply(desired(configRed), forceOrdering: false)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let resized = frame.insetBy(dx: -20, dy: 0)
        _ = applier.apply(desired(configRed, frame: resized), forceOrdering: false, refreshCornerRadii: false)
        let cachedCorners = panel.renderedCornerRadii
        let refresh = expectation(description: "size refresh")
        probe.onRequest = { refresh.fulfill() }
        _ = applier.apply(desired(configRed, frame: resized), forceOrdering: false)
        await fulfillment(of: [refresh], timeout: failureBound)
        XCTAssertEqual(panel.renderedCornerRadii, cachedCorners)
        let retry = expectation(description: "old size rejected")
        applier.onCornerSampleResolved = { retry.fulfill() }
        probe.complete(sample(WindowCornerRadii(uniform: 30)))
        await fulfillment(of: [retry], timeout: failureBound)
        let retryStarted = expectation(description: "retry")
        probe.onRequest = { retryStarted.fulfill() }
        _ = applier.apply(desired(configRed, frame: resized), forceOrdering: false)
        await fulfillment(of: [retryStarted], timeout: failureBound)
        XCTAssertEqual(panel.renderedCornerRadii, cachedCorners)
        let accepted = expectation(description: "current size accepted")
        applier.onCornerSampleResolved = { accepted.fulfill() }
        probe.complete(sample(WindowCornerRadii(uniform: 12), size: resized.size))
        await fulfillment(of: [accepted], timeout: failureBound)
        _ = applier.apply(desired(configRed, frame: resized), forceOrdering: false)
        XCTAssertNotEqual(panel.renderedCornerRadii, cachedCorners)
        XCTAssertEqual(probe.requests.count, 3)
    }

    @MainActor
    func testDeferredLevelKeepsMovingAndAppliesLatestFrameWithoutAnotherQuery() async {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredLevelProbe()
        let applier = BorderSurfaceApplier(
            borderWindowOperations: probe.operations(recorder),
            cornerSampleProvider: { _ in nil }
        )
        defer { applier.cleanup() }
        let started = expectation(description: "query started")
        probe.onRequest = { started.fulfill() }
        let resolved = expectation(description: "level resolved")
        applier.onWindowLevelResolved = { resolved.fulfill() }
        _ = applier.apply(desired(configRed), forceOrdering: false)
        await fulfillment(of: [started], timeout: failureBound)
        var latestFrame = frame
        for offset in 1 ... 500 {
            latestFrame = frame.offsetBy(dx: CGFloat(offset), dy: 0)
            let outcome = applier.apply(desired(configRed, frame: latestFrame), forceOrdering: false)
            XCTAssertFalse(outcome.needsWindowLevelRetry)
        }
        XCTAssertEqual(probe.requests, [77])
        XCTAssertEqual(recorder.windowInfoQueryCount, 0)
        XCTAssertEqual(recorder.orderCalls.first?.level, 0)
        probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 8, frame: .zero))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = applier.apply(desired(configRed, frame: latestFrame), forceOrdering: false)
        XCTAssertEqual(recorder.orderCalls.last?.level, 8)
        XCTAssertEqual(
            recorder.layerPanels.last?.surfaceFrame,
            latestFrame.insetBy(dx: -4, dy: -4).integral
        )
        _ = applier.apply(desired(configRed, frame: latestFrame), forceOrdering: false)
        XCTAssertEqual(probe.requests, [77])
    }

    @MainActor
    func testDeferredLevelRejectsAtoBtoAAndCoalescesToLatestTarget() async {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredLevelProbe()
        let window = BorderWindow(config: configRed, operations: probe.operations(recorder))
        let first = expectation(description: "first A read")
        probe.onRequest = { first.fulfill() }
        _ = window.update(frame: frame, targetToken: token())
        await fulfillment(of: [first], timeout: failureBound)
        _ = window.update(frame: frame, targetToken: token(windowId: 78))
        _ = window.update(frame: frame, targetToken: token())
        let newest = expectation(description: "new A read")
        probe.onRequest = { newest.fulfill() }
        let resolved = expectation(description: "only current A accepted")
        window.onWindowLevelResolved = { resolved.fulfill() }
        probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 99, frame: .zero))
        await fulfillment(of: [newest], timeout: failureBound)
        XCTAssertFalse(window.hasDeferredLevelUpdate)
        XCTAssertEqual(window.appliedTargetLevel, 0)
        XCTAssertEqual(probe.requests, [77, 77])
        probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 7, frame: .zero))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = window.update(frame: frame, targetToken: token())
        XCTAssertEqual(window.appliedTargetLevel, 7)
        XCTAssertEqual(probe.requests.count, 2)
    }

    @MainActor
    func testDeferredLevelInvalidResultsRetryOnceWithoutFrameLoop() async {
        let invalid: [WindowServerInfo?] = [
            nil,
            WindowServerInfo(id: 78, pid: 1234, level: 8, frame: .zero),
            WindowServerInfo(id: 77, pid: 4321, level: 8, frame: .zero)
        ]
        for info in invalid {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredLevelProbe()
            let window = BorderWindow(config: configRed, operations: probe.operations(recorder))
            for attempt in 0 ..< 2 {
                let started = expectation(description: "read \(attempt)")
                let resolved = expectation(description: "failure \(attempt)")
                probe.onRequest = { started.fulfill() }
                window.onWindowLevelResolved = { resolved.fulfill() }
                _ = window.update(frame: frame, targetToken: token())
                await fulfillment(of: [started], timeout: failureBound)
                let orderCount = recorder.orderCalls.count
                for offset in 1 ... 50 {
                    _ = window.update(
                        frame: frame.offsetBy(dx: CGFloat(offset), dy: 0), targetToken: token()
                    )
                    XCTAssertFalse(window.needsWindowLevelRetry)
                }
                XCTAssertEqual(recorder.orderCalls.count, orderCount)
                probe.complete(info)
                await fulfillment(of: [resolved], timeout: failureBound)
                XCTAssertEqual(window.needsWindowLevelRetry, attempt == 0)
            }
            _ = window.update(frame: frame, targetToken: token())
            for offset in 1 ... 50 {
                _ = window.update(frame: frame.offsetBy(dx: CGFloat(offset), dy: 0), targetToken: token())
            }
            XCTAssertFalse(window.needsWindowLevelRetry)
            XCTAssertEqual(probe.requests.count, 2)
            XCTAssertEqual(window.appliedTargetLevel, 0)
        }
    }

    @MainActor
    func testDeferredLevelHideAndDestroyRejectOldResultsBeforeSameTargetReturns() async {
        for destroy in [false, true] {
            let recorder = BorderOperationsRecorder()
            let probe = DeferredLevelProbe()
            let window = BorderWindow(config: configRed, operations: probe.operations(recorder))
            let first = expectation(description: "old instance read")
            probe.onRequest = { first.fulfill() }
            _ = window.update(frame: frame, targetToken: token())
            await fulfillment(of: [first], timeout: failureBound)
            if destroy { window.destroy() } else { window.hide() }
            _ = window.update(frame: frame, targetToken: token())
            let next = expectation(description: "new lifetime read")
            probe.onRequest = { next.fulfill() }
            probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 99, frame: .zero))
            await fulfillment(of: [next], timeout: failureBound)
            XCTAssertFalse(window.hasDeferredLevelUpdate)
            XCTAssertEqual(window.appliedTargetLevel, 0)
            let resolved = expectation(description: "current lifetime accepted")
            window.onWindowLevelResolved = { resolved.fulfill() }
            probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 8, frame: .zero))
            await fulfillment(of: [resolved], timeout: failureBound)
            _ = window.update(frame: frame, targetToken: token())
            XCTAssertEqual(window.appliedTargetLevel, 8)
            XCTAssertEqual(recorder.layerPanels.count, destroy ? 2 : 1)
        }
    }

    @MainActor
    func testDeferredLevelPendingRefreshReusesOnlySameTargetCache() async {
        let recorder = BorderOperationsRecorder()
        let probe = DeferredLevelProbe()
        let window = BorderWindow(config: configRed, operations: probe.operations(recorder))
        let first = expectation(description: "first query")
        probe.onRequest = { first.fulfill() }
        _ = window.update(frame: frame, targetToken: token())
        await fulfillment(of: [first], timeout: failureBound)
        let resolved = expectation(description: "first level")
        window.onWindowLevelResolved = { resolved.fulfill() }
        probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 8, frame: .zero))
        await fulfillment(of: [resolved], timeout: failureBound)
        _ = window.update(frame: frame, targetToken: token())
        let refresh = expectation(description: "same target refresh")
        probe.onRequest = { refresh.fulfill() }
        window.reorder(relativeTo: token())
        XCTAssertEqual(window.appliedTargetLevel, 8)
        await fulfillment(of: [refresh], timeout: failureBound)
        _ = window.update(frame: frame, targetToken: token(windowId: 78))
        XCTAssertEqual(window.appliedTargetLevel, 0)
        let second = expectation(description: "new target query")
        probe.onRequest = { second.fulfill() }
        probe.complete(WindowServerInfo(id: 77, pid: 1234, level: 99, frame: .zero))
        await fulfillment(of: [second], timeout: failureBound)
        let secondResolved = expectation(description: "second target level")
        window.onWindowLevelResolved = { secondResolved.fulfill() }
        probe.complete(WindowServerInfo(id: 78, pid: 1234, level: 7, frame: .zero))
        await fulfillment(of: [secondResolved], timeout: failureBound)
        _ = window.update(frame: frame, targetToken: token(windowId: 78))
        XCTAssertEqual(window.appliedTargetLevel, 7)
        XCTAssertEqual(probe.requests, [77, 77, 78])
    }

    @MainActor
    func testNativeRimCornersNormalizeToTargetSize() throws {
        let recorder = BorderOperationsRecorder()
        let window = BorderWindow(config: configRed, operations: recorder.operations())
        defer { window.destroy() }
        XCTAssertTrue(window.update(
            frame: CGRect(x: 0, y: 0, width: 100, height: 50),
            targetToken: token(), cornerRadii: WindowCornerRadii(uniform: 80)
        ))
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        XCTAssertEqual(panel.renderedCornerRadii, WindowCornerRadii(uniform: 25))
    }

    @MainActor
    func testFallbackCornerRadiiUsesSystemDefaultWhenCornersUnavailable() async {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder) { _ in nil }
        defer { applier.cleanup() }

        _ = applier.apply(desired(configRed), forceOrdering: false)
        let panel = recorder.layerPanels.first
        XCTAssertEqual(panel?.renderedCornerRadii, WindowCornerRadii.systemDefault)
    }
}

final class WindowCornerRadiiTests: XCTestCase {
    @MainActor
    func testParserPreservesFourFractionalValues() {
        let values = [
            NSNumber(value: 11.5),
            NSNumber(value: 12.25),
            NSNumber(value: 13.75),
            NSNumber(value: 14.5)
        ] as CFArray

        XCTAssertEqual(
            SkyLight.parseCornerRadii(values),
            WindowCornerRadii(topLeft: 11.5, topRight: 12.25, bottomLeft: 14.5, bottomRight: 13.75)
        )
    }

    @MainActor
    func testParserAcceptsUniformValueAndRejectsMalformedValues() {
        let uniform = [NSNumber(value: 11.5)] as CFArray
        let partial = [NSNumber(value: 1), NSNumber(value: 2)] as CFArray
        let excessive = [
            NSNumber(value: 1),
            NSNumber(value: 2),
            NSNumber(value: 3),
            NSNumber(value: 4),
            NSNumber(value: 5)
        ] as CFArray
        let negative = [NSNumber(value: -1)] as CFArray
        let nonfinite = [NSNumber(value: Double.nan)] as CFArray
        let nonnumber = [NSString(string: "11.5")] as CFArray

        XCTAssertEqual(SkyLight.parseCornerRadii(uniform), WindowCornerRadii(uniform: 11.5))
        XCTAssertNil(SkyLight.parseCornerRadii(partial))
        XCTAssertNil(SkyLight.parseCornerRadii(excessive))
        XCTAssertNil(SkyLight.parseCornerRadii(negative))
        XCTAssertNil(SkyLight.parseCornerRadii(nonfinite))
        XCTAssertNil(SkyLight.parseCornerRadii(nonnumber))
    }

    @MainActor
    func testCornerSampleRecordsObservedSizeAndSource() {
        let resolved = [NSNumber(value: 20)] as CFArray
        let malformedResolved = [NSNumber(value: -1)] as CFArray
        let raw = [NSNumber(value: 11.5)] as CFArray
        let observedSize = CGSize(width: 800, height: 600)

        XCTAssertEqual(
            SkyLight.cornerSample(resolved: resolved, raw: raw, observedSize: observedSize),
            WindowCornerSample(
                radii: WindowCornerRadii(uniform: 20),
                observedSize: observedSize,
                source: .resolved
            )
        )
        XCTAssertEqual(
            SkyLight.cornerSample(resolved: malformedResolved, raw: raw, observedSize: observedSize),
            WindowCornerSample(
                radii: WindowCornerRadii(uniform: 11.5),
                observedSize: observedSize,
                source: .raw
            )
        )
    }

    @MainActor
    /// Zero radii reported by the server are an invalid (not-yet-materialized)
    /// reading: the sample must fall through to raw radii, or to nil, so a square
    /// ring is never cached while rapidly cycling focus.
    func testCornerSampleTreatsZeroRadiiAsInvalidReading() {
        let zeroResolved = [
            NSNumber(value: 0),
            NSNumber(value: 0),
            NSNumber(value: 0),
            NSNumber(value: 0)
        ] as CFArray
        let raw = [NSNumber(value: 11.5)] as CFArray
        let observedSize = CGSize(width: 800, height: 600)

        XCTAssertEqual(
            SkyLight.cornerSample(resolved: zeroResolved, raw: raw, observedSize: observedSize),
            WindowCornerSample(
                radii: WindowCornerRadii(uniform: 11.5),
                observedSize: observedSize,
                source: .raw
            )
        )
        XCTAssertNil(
            SkyLight.cornerSample(resolved: zeroResolved, raw: nil, observedSize: observedSize)
        )
        XCTAssertNil(
            SkyLight.cornerSample(resolved: zeroResolved, raw: zeroResolved, observedSize: observedSize)
        )
    }

    @MainActor
    /// OmniWM stores a user-selected square corner as `squareStoredRadius` (0.01),
    /// so a small nonzero reading is the truth for that window and must survive the
    /// zero-sample rejection instead of falling back to the default rounded radii.
    func testCornerSampleKeepsUserSelectedSquareRadius() {
        let square = GlobalWindowCornerPreferences.squareStoredRadius
        let radii = [
            NSNumber(value: square),
            NSNumber(value: square),
            NSNumber(value: square),
            NSNumber(value: square)
        ] as CFArray
        let observedSize = CGSize(width: 800, height: 600)

        XCTAssertEqual(
            SkyLight.cornerSample(resolved: radii, raw: nil, observedSize: observedSize),
            WindowCornerSample(
                radii: WindowCornerRadii(uniform: square),
                observedSize: observedSize,
                source: .resolved
            )
        )
    }

    @MainActor
    func testCornerSampleRejectsInvalidObservedSize() {
        let raw = [NSNumber(value: 11.5)] as CFArray

        XCTAssertNil(
            SkyLight.cornerSample(
                resolved: nil,
                raw: raw,
                observedSize: CGSize(width: 0, height: 600)
            )
        )
    }

    @MainActor
    func testDiagnosticCornerSamplesParseResolvedAndRawIndependently() {
        let resolved = [NSNumber(value: 20)] as CFArray
        let raw = [NSNumber(value: 11.5)] as CFArray
        let observedSize = CGSize(width: 800, height: 600)

        let samples = SkyLight.diagnosticCornerSamples(
            resolved: resolved,
            raw: raw,
            observedSize: observedSize
        )

        XCTAssertEqual(samples.resolved?.radii, WindowCornerRadii(uniform: 20))
        XCTAssertEqual(samples.resolved?.source, .resolved)
        XCTAssertEqual(samples.raw?.radii, WindowCornerRadii(uniform: 11.5))
        XCTAssertEqual(samples.raw?.source, .raw)
    }

    func testNormalizationPreventsOverlappingArcs() {
        let normalized = WindowCornerRadii(uniform: 80).normalized(to: CGSize(width: 100, height: 50))

        XCTAssertEqual(normalized, WindowCornerRadii(uniform: 25))
    }

    @MainActor
    func testNativeCornerABIMatchesAndRoundTripsDistinctEllipticalRadii() {
        guard omniwm_layer_border_available() else {
            XCTFail("Native corner method ABI must match before invoking it")
            return
        }
        let layer = CALayer()
        layer.cornerRadii = CACornerRadii(
            topLeft: CGSize(width: 1, height: 2),
            topRight: CGSize(width: 3, height: 4),
            bottomRight: CGSize(width: 5, height: 6),
            bottomLeft: CGSize(width: 7, height: 8)
        )
        let radii = layer.cornerRadii
        XCTAssertEqual(radii.topLeft, CGSize(width: 1, height: 2))
        XCTAssertEqual(radii.topRight, CGSize(width: 3, height: 4))
        XCTAssertEqual(radii.bottomRight, CGSize(width: 5, height: 6))
        XCTAssertEqual(radii.bottomLeft, CGSize(width: 7, height: 8))
    }

    @MainActor
    private func borderFrameFixture() throws -> (controller: WMController, entry: WindowState) {
        let controller = WindowAdmissionTestSupport.controller(prefix: "BorderSurfaceTests")
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        let token = WindowToken(pid: 813_101, windowId: 813_102)
        _ = controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token),
            pid: token.pid,
            windowId: token.windowId,
            to: workspaceId,
            mode: .floating
        )
        let cached = CGRect(x: 80, y: 90, width: 700, height: 500)
        controller.workspaceManager.updateFloatingGeometry(frame: cached, for: token)
        return (controller, try XCTUnwrap(controller.workspaceManager.entry(for: token)))
    }

    @MainActor
    /// Live bounds win for border placement even while an AX write is still pending,
    /// because apps apply writes late and the ring must hug what is presented.
    func testBorderFramePrefersLiveBoundsEvenWhileAXWriteIsPending() throws {
        let fixture = try borderFrameFixture()
        let pending = CGRect(x: 10, y: 20, width: 900, height: 600)
        let live = CGRect(x: 40, y: 50, width: 800, height: 500)
        let reference = try XCTUnwrap(fixture.entry.axRef)
        let target = AXFrameApplicationTarget(
            pid: fixture.entry.pid,
            window: reference,
            frame: pending
        )
        XCTAssertNotNil(fixture.controller.axManager.stageFrameWrite(for: target))

        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in live })
        XCTAssertEqual(world.borderFrame(for: fixture.entry), live)

        fixture.controller.axManager.cancelPendingFrameJobs([
            (pid: fixture.entry.pid, windowId: fixture.entry.windowId)
        ], reason: "test")
        XCTAssertNil(fixture.controller.axManager.pendingFrameWrite(for: fixture.entry.windowId))
        XCTAssertEqual(world.borderFrame(for: fixture.entry), live)
    }

    @MainActor
    /// When live bounds cannot be queried, a pending AX write is the next best
    /// authority for the border frame.
    func testBorderFrameFallsBackToPendingAXWriteWhenLiveBoundsAreUnavailable() throws {
        let fixture = try borderFrameFixture()
        let pending = CGRect(x: 10, y: 20, width: 900, height: 600)
        let reference = try XCTUnwrap(fixture.entry.axRef)
        let target = AXFrameApplicationTarget(
            pid: fixture.entry.pid,
            window: reference,
            frame: pending
        )
        XCTAssertNotNil(fixture.controller.axManager.stageFrameWrite(for: target))

        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in nil })
        XCTAssertEqual(world.borderFrame(for: fixture.entry), pending)
    }

    @MainActor
    func testBorderTakesThePendingWriteDuringMotionAndLiveBoundsOnceMotionEnds() throws {
        let fixture = try borderFrameFixture()
        fixture.controller.hasStartedServices = true
        XCTAssertTrue(fixture.controller.workspaceManager.setManagedFocus(
            fixture.entry.token,
            in: fixture.entry.workspaceId
        ))
        let pending = CGRect(x: 10, y: 20, width: 900, height: 600)
        let delayedWindow = CGRect(x: 40, y: 50, width: 800, height: 500)
        XCTAssertNotNil(fixture.controller.axManager.stageFrameWrite(for: AXFrameApplicationTarget(
            pid: fixture.entry.pid,
            window: try XCTUnwrap(fixture.entry.axRef),
            frame: pending
        )))
        var liveReads = 0
        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in
            liveReads += 1
            return delayedWindow
        })
        let driver = fixture.controller.workspaceManager.animationDriver

        XCTAssertNotNil(driver.beginGesture(in: fixture.entry.workspaceId, isTrackpad: true))
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.frame, pending)
        XCTAssertEqual(liveReads, 0)

        driver.removeMotions(for: [fixture.entry.workspaceId])
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.frame, delayedWindow)
        XCTAssertEqual(liveReads, 1)
    }

    @MainActor
    func testBorderIsMovingOnlyWhileItsWorkspaceHasMotion() throws {
        let fixture = try borderFrameFixture()
        fixture.controller.hasStartedServices = true
        XCTAssertTrue(fixture.controller.workspaceManager.setManagedFocus(
            fixture.entry.token,
            in: fixture.entry.workspaceId
        ))
        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in nil })
        let driver = fixture.controller.workspaceManager.animationDriver
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.isMoving, false)
        XCTAssertNotNil(driver.beginGesture(in: fixture.entry.workspaceId, isTrackpad: true))
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.isMoving, true)
        XCTAssertEqual(
            SurfaceDerivation.deriveAnimationBorder(world: world, previous: nil)?.isMoving,
            true
        )
        driver.removeMotions(for: [fixture.entry.workspaceId])
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.isMoving, false)
    }

    @MainActor
    func testBorderReadsLiveBoundsDuringMotionWhenNoPlannedFrameIsKnown() throws {
        let fixture = try borderFrameFixture()
        fixture.controller.hasStartedServices = true
        XCTAssertTrue(fixture.controller.workspaceManager.setWindowMode(.tiling, for: fixture.entry.token))
        XCTAssertTrue(fixture.controller.workspaceManager.setManagedFocus(
            fixture.entry.token,
            in: fixture.entry.workspaceId
        ))
        let live = CGRect(x: 40, y: 50, width: 800, height: 500)
        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in live })
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fixture.entry.token))
        XCTAssertNil(world.cachedBorderFrame(for: entry))
        XCTAssertNotNil(
            fixture.controller.workspaceManager.animationDriver.beginGesture(in: entry.workspaceId, isTrackpad: true)
        )
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.frame, live)
    }

    @MainActor
    /// After an AX write settles, a divergent live frame is used for the border.
    func testBorderFrameUsesDivergentLiveBoundsAfterAXWriteSettles() throws {
        let fixture = try borderFrameFixture()
        let live = CGRect(x: 40, y: 50, width: 800, height: 500)
        fixture.controller.axManager.confirmFrameWrite(
            for: fixture.entry.windowId,
            frame: CGRect(x: 10, y: 20, width: 900, height: 600)
        )

        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in live })
        XCTAssertEqual(world.borderFrame(for: fixture.entry), live)
    }

    @MainActor
    /// With no live bounds and no pending write, the cached layout frame backs up
    /// border placement.
    func testBorderFrameFallsBackToCacheWhenLiveBoundsAreUnavailable() throws {
        let fixture = try borderFrameFixture()
        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in nil })

        XCTAssertEqual(world.borderFrame(for: fixture.entry), fixture.entry.floatingState?.lastFrame)
    }

    @MainActor
    /// Animation keeps the cached frame during ticks but the completed derivation
    /// returns to live bounds.
    func testCompletedBorderDerivationReturnsToLiveBoundsAfterAnimation() throws {
        let fixture = try borderFrameFixture()
        fixture.controller.hasStartedServices = true
        fixture.controller.settings.borders.enabled = true
        XCTAssertTrue(fixture.controller.workspaceManager.setManagedFocus(
            fixture.entry.token,
            in: fixture.entry.workspaceId
        ))
        let cached = try XCTUnwrap(fixture.entry.floatingState?.lastFrame)
        let live = CGRect(x: 140, y: 150, width: 800, height: 500)
        let world = WorldView(controller: fixture.controller, liveBoundsProvider: { _ in live })
        let previous = DesiredBorderSurface(
            token: fixture.entry.token,
            frame: cached,
            config: BorderConfig.from(
                settings: fixture.controller.settings,
                isDark: fixture.controller.borderUsesDarkAppearance
            )
        )

        XCTAssertEqual(SurfaceDerivation.deriveAnimationBorder(world: world, previous: previous)?.frame, cached)
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world)?.frame, live)
    }

    @MainActor
    func testAnimationBorderKeepsRoundedConsumedWindowFrameAfterReadback() throws {
        let (controller, initialEntry) = try borderFrameFixture()
        XCTAssertTrue(controller.workspaceManager.setWindowMode(.tiling, for: initialEntry.token))
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: initialEntry.token))
        controller.hasStartedServices = true
        controller.settings.borders.enabled = true
        defer { controller.hasStartedServices = false }
        XCTAssertTrue(controller.workspaceManager.setManagedFocus(entry.token, in: entry.workspaceId))
        let fullHeight = CGRect(x: 10, y: 10, width: 1265, height: 1395)
        let target = CGRect(x: 10, y: 10, width: 1265, height: 692.5)
        let observed = CGRect(x: 10, y: 9, width: 1265, height: 693)
        controller.axManager.confirmFrameWrite(for: entry.windowId, frame: fullHeight)
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in
            XCTFail("Animation border must not query live bounds")
            return nil
        })
        let originalBorder = try XCTUnwrap(SurfaceDerivation.deriveAnimationBorder(world: world, previous: nil))
        XCTAssertEqual(originalBorder.frame, fullHeight)
        let reference = try XCTUnwrap(entry.axRef)
        let request = try XCTUnwrap(controller.axManager.stageFrameWrite(for: .init(
            pid: entry.pid, window: reference, frame: target
        )))
        let pendingBorder = try XCTUnwrap(SurfaceDerivation.deriveAnimationBorder(
            world: world,
            previous: originalBorder
        ))
        XCTAssertEqual(pendingBorder.frame, target)

        let outcome = controller.axManager.frameLedger.handleFrameApplyResults([AXFrameApplyResult(
            requestId: request.requestId,
            pid: request.pid,
            windowId: request.windowId,
            expectedWindow: request.expectedWindow,
            targetFrame: request.frame,
            currentFrameHint: request.currentFrameHint,
            writeResult: AXFrameWriteResult(
                observedFrame: observed,
                writeOrder: .sizeThenPosition,
                sizeError: .success,
                positionError: .success,
                failureReason: axFrameMatches(observed, target: target, components: .all) ? nil : .verificationMismatch
            ),
            didAttemptWrite: true
        )])

        XCTAssertTrue(outcome.retries.isEmpty)
        XCTAssertFalse(controller.axManager.hasPendingFrameWrite(for: entry.windowId))
        let observedBorder = try XCTUnwrap(SurfaceDerivation.deriveAnimationBorder(
            world: world,
            previous: pendingBorder
        ))
        XCTAssertEqual(observedBorder.frame, observed)
        XCTAssertEqual(SurfaceDerivation.deriveAnimationBorder(world: world, previous: observedBorder)?.frame, observed)
    }

    @MainActor
    func testFloatingToTilingBorderFrameUsesAcceptedTiledFrameOverStaleObservedFrame() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "BorderSurfaceTests")
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        let token = WindowToken(pid: 813_001, windowId: 813_002)
        _ = controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token),
            pid: token.pid,
            windowId: token.windowId,
            to: workspaceId,
            mode: .floating
        )
        let floatingFrame = CGRect(x: 80, y: 90, width: 700, height: 500)
        controller.workspaceManager.updateFloatingGeometry(frame: floatingFrame, for: token)
        let floatingEntry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        XCTAssertEqual(WorldView(controller: controller).cachedBorderFrame(for: floatingEntry), floatingFrame)

        XCTAssertTrue(controller.workspaceManager.setWindowMode(.tiling, for: token))
        let tiledFrame = CGRect(x: 12, y: 18, width: 1_100, height: 760)
        controller.axManager.confirmFrameWrite(for: token.windowId, frame: tiledFrame)
        let tiledEntry = try XCTUnwrap(controller.workspaceManager.entry(for: token))

        XCTAssertEqual(tiledEntry.observedState.frame, floatingFrame)
        XCTAssertEqual(WorldView(controller: controller).cachedBorderFrame(for: tiledEntry), tiledFrame)
    }
}

extension BorderSurfaceTests {
    @MainActor
    func testSettlingOnAnUnchangedFrameIsNotShortCircuited() throws {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }
        var desired = DesiredBorderSurface(token: token(), frame: frame, config: configRed, isMoving: true)
        XCTAssertTrue(applier.apply(desired, forceOrdering: false, refreshCornerRadii: false).didApply)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        let moved = frame.offsetBy(dx: 40 + 1 / recorder.backingScale, dy: 0)
        desired.frame = moved
        XCTAssertTrue(applier.apply(desired, forceOrdering: false, refreshCornerRadii: false).didApply)
        let geometry = configRed.resolvedGeometry(for: moved, scale: recorder.backingScale)
        XCTAssertNotEqual(panel.surfaceFrame, geometry.surfaceFrame.integral)

        desired.isMoving = false
        XCTAssertTrue(applier.apply(desired, forceOrdering: false, refreshCornerRadii: false).didApply)
        XCTAssertEqual(panel.surfaceFrame, geometry.surfaceFrame.integral)
    }

    @MainActor
    func testPictureBorderUsesDisplayScaleAndKeepsFullGeometryWhileClipChanges() throws {
        for scale in [CGFloat(1), CGFloat(2)] {
            let recorder = BorderOperationsRecorder()
            let window = BorderWindow(config: configRed, operations: recorder.operations())
            defer { window.destroy() }
            let display = CGRect(origin: .zero, size: CGSize(width: frame.width * 4, height: frame.height * 4))
            let presentation = BorderPresentation(
                windowId: 701, displayFrame: display, scale: scale,
                otherDisplayFrames: [display.offsetBy(dx: 0, dy: display.height)]
            )
            let picturedFrame = CGRect(
                origin: CGPoint(x: frame.minX, y: display.maxY - frame.height / 4), size: frame.size
            )
            XCTAssertFalse(display.contains(picturedFrame.center))
            XCTAssertTrue(window.update(frame: picturedFrame, targetToken: token(), presentation: presentation))
            let panel = try XCTUnwrap(recorder.layerPanels.first)
            let geometry = configRed.resolvedGeometry(for: picturedFrame, scale: scale)
            XCTAssertEqual(panel.surfaceFrame, geometry.surfaceFrame.integral.intersection(display))
            XCTAssertEqual(window.frameOnScreen, panel.surfaceFrame)
            XCTAssertEqual(panel.borderLayer.frame.size, geometry.targetFrame.size)
            XCTAssertEqual(panel.borderLayer.contentsScale, scale)
            XCTAssertEqual(
                panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                geometry.targetFrame
            )
            XCTAssertEqual(recorder.backingScaleQueryCount, 1)
            XCTAssertNil(window.deferredLevelTask)
            XCTAssertEqual(recorder.orderCalls.map(\.targetWindowId), [presentation.windowId])
            XCTAssertEqual(recorder.orderCalls.map(\.level), [NSWindow.Level.normal.rawValue])
            let redrawCount = panel.borderUpdateCount
            let moved = picturedFrame.offsetBy(dx: 0, dy: -frame.height / 4)
            XCTAssertTrue(window.update(frame: moved, targetToken: token(), presentation: presentation))
            let movedGeometry = configRed.resolvedGeometry(for: moved, scale: scale)
            XCTAssertEqual(panel.surfaceFrame, movedGeometry.surfaceFrame.integral.intersection(display))
            XCTAssertEqual(
                panel.borderLayer.frame.offsetBy(dx: panel.surfaceFrame.minX, dy: panel.surfaceFrame.minY),
                movedGeometry.targetFrame
            )
            XCTAssertEqual(panel.borderUpdateCount, redrawCount)
            XCTAssertEqual(recorder.backingScaleQueryCount, 1)
            XCTAssertEqual(recorder.orderCalls.count, 1)
            XCTAssertNil(window.deferredLevelTask)
        }
    }

    @MainActor
    func testSameFramePictureChangesUpdateClipAndRestoreNativeOrdering() throws {
        let recorder = BorderOperationsRecorder()
        let applier = makeApplier(recorder)
        defer { applier.cleanup() }
        let display = CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: frame.height / 2))
        var pictured = desired(configRed)
        pictured.presentation = BorderPresentation(
            windowId: 702, displayFrame: display, scale: recorder.backingScale,
            otherDisplayFrames: [frame.offsetBy(dx: 0, dy: display.height)]
        )
        XCTAssertTrue(applier.apply(pictured, forceOrdering: false).didApply)
        XCTAssertNil(applier.cornerQueryTask)
        let panel = try XCTUnwrap(recorder.layerPanels.first)
        XCTAssertEqual(panel.surfaceFrame, display)
        let redrawCount = panel.borderUpdateCount
        pictured.presentation?.displayFrame = frame
        XCTAssertTrue(applier.apply(pictured, forceOrdering: false).didApply)
        XCTAssertEqual(panel.surfaceFrame, frame)
        XCTAssertEqual(panel.borderUpdateCount, redrawCount)
        XCTAssertEqual(recorder.orderCalls.map(\.targetWindowId), [try XCTUnwrap(pictured.presentation).windowId])
        let native = desired(configRed)
        XCTAssertTrue(applier.apply(native, forceOrdering: false, refreshCornerRadii: false).didApply)
        XCTAssertEqual(
            recorder.orderCalls.map(\.targetWindowId),
            [try XCTUnwrap(pictured.presentation).windowId, UInt32(token().windowId)]
        )
        XCTAssertEqual(
            panel.surfaceFrame,
            configRed.resolvedGeometry(for: frame, scale: recorder.backingScale).surfaceFrame.integral
        )
        XCTAssertEqual(panel.borderUpdateCount, redrawCount)
        XCTAssertTrue(applier.apply(pictured, forceOrdering: false).didApply)
        XCTAssertEqual(recorder.orderCalls.last?.targetWindowId, pictured.presentation?.windowId)
        XCTAssertEqual(recorder.orderCalls.count, 3)
        XCTAssertNil(applier.cornerQueryTask)
        XCTAssertTrue(applier.apply(pictured, forceOrdering: true).didApply)
        XCTAssertEqual(recorder.orderCalls.last?.targetWindowId, pictured.presentation?.windowId)
        XCTAssertEqual(recorder.orderCalls.count, 4)
    }

    @MainActor
    func testFocusedPictureBorderPersistsThroughRevealUntilNativeCompletion() throws {
        let (controller, entry) = try reconcileFixture(monitorSize: CGSize(width: 1000, height: 1600))
        let monitor = try XCTUnwrap(controller.workspaceManager.monitor(for: entry.workspaceId))
        XCTAssertEqual(controller.settings.monitors.effectiveOrientation(for: monitor), .vertical)
        let snapshot = LayoutMonitorSnapshot(
            monitorId: monitor.id, displayId: monitor.displayId, frame: monitor.frame,
            visibleFrame: monitor.frame, workingFrame: monitor.frame,
            fullscreenLayoutFrame: monitor.frame, scale: 2, orientation: .vertical
        )
        let picturedFrame = CGRect(
            origin: CGPoint(x: frame.minX, y: monitor.frame.maxY - frame.height / 2), size: frame.size
        )
        let picture = NiriEdgePictures.Picture(
            workspaceId: entry.workspaceId, monitor: snapshot,
            geometry: try XCTUnwrap(NiriEdgePictureGeometry(frame: picturedFrame, displayFrame: monitor.frame))
        )
        let surface = PictureSurface(windowId: 703)
        picture.surface = surface
        controller.niriEdgePictures.pictures[entry.token] = picture
        defer { controller.niriEdgePictures.reset() }
        controller.workspaceManager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: monitor.id, reason: .layoutTransient(.right)),
            for: entry.token
        )
        let world = WorldView(controller: controller, liveBoundsProvider: { _ in
            XCTFail("A mounted picture owns border geometry until native completion")
            return nil
        })
        XCTAssertNotNil(controller.niriEdgePictures.presentation(for: entry.token))
        let pictured = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertEqual(pictured.frame, picturedFrame)
        XCTAssertEqual(pictured.presentation, BorderPresentation(
            windowId: try XCTUnwrap(surface.windowId), displayFrame: monitor.frame, scale: snapshot.scale,
            isMoving: true
        ))
        XCTAssertEqual(SurfaceDerivation.deriveAnimationBorder(world: world, previous: nil), pictured)
        picture.revealFrame = frame
        picture.geometry = try XCTUnwrap(NiriEdgePictureGeometry(frame: frame, displayFrame: monitor.frame))
        controller.workspaceManager.setHiddenState(nil, for: entry.token)
        let revealing = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: world))
        XCTAssertEqual(revealing.frame, frame)
        XCTAssertEqual(revealing.presentation, pictured.presentation)
        controller.niriEdgePictures.frameApplicationEnded(token: entry.token, targetFrame: frame)
        XCTAssertEqual(SurfaceDerivation.deriveBorder(world: world), revealing)
        controller.niriEdgePictures.frameApplicationEnded(token: entry.token, targetFrame: frame, confirmedFrame: frame)
        let nativeWorld = WorldView(controller: controller, liveBoundsProvider: { _ in self.frame })
        let native = try XCTUnwrap(SurfaceDerivation.deriveBorder(world: nativeWorld))
        XCTAssertEqual(native.frame, revealing.frame)
        XCTAssertNil(native.presentation)
    }

    @MainActor
    func testPictureDoesNotMakeScratchpadOrMinimizedWindowBorderDisplayable() throws {
        let (controller, entry) = try reconcileFixture(monitorSize: CGSize(width: 1000, height: 1600))
        let monitor = try XCTUnwrap(controller.workspaceManager.monitor(for: entry.workspaceId))
        let snapshot = LayoutMonitorSnapshot(
            monitorId: monitor.id, displayId: monitor.displayId, frame: monitor.frame,
            visibleFrame: monitor.frame, workingFrame: monitor.frame,
            fullscreenLayoutFrame: monitor.frame, scale: 2, orientation: .vertical
        )
        let picture = NiriEdgePictures.Picture(
            workspaceId: entry.workspaceId, monitor: snapshot,
            geometry: try XCTUnwrap(NiriEdgePictureGeometry(frame: frame, displayFrame: monitor.frame))
        )
        picture.surface = PictureSurface(windowId: 704)
        controller.niriEdgePictures.pictures[entry.token] = picture
        defer { controller.niriEdgePictures.reset() }
        let world = WorldView(controller: controller)
        controller.workspaceManager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: monitor.id, reason: .scratchpad),
            for: entry.token
        )
        XCTAssertNotNil(controller.niriEdgePictures.presentation(for: entry.token))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
        controller.workspaceManager.setHiddenState(nil, for: entry.token)
        controller.workspaceManager.setWindowMinimized(true, token: entry.token)
        XCTAssertNotNil(controller.niriEdgePictures.presentation(for: entry.token))
        XCTAssertNil(SurfaceDerivation.deriveBorder(world: world))
    }
}
