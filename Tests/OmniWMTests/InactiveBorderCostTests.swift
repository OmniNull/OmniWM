// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#if OMNIWM_LIVE_CHECKS
    import CoreGraphics
    @testable import OmniWM
    import XCTest

    final class InactiveBorderCostTests: XCTestCase {
        @MainActor
        func testReconcileCostByWindowCount() throws {
            for count in [2, 4, 8, 16] {
                for inactive in [false, true] {
                    try measure(windows: count, inactive: inactive)
                }
            }
        }

        @MainActor
        private func measure(windows: Int, inactive: Bool) throws {
            let controller = WindowAdmissionTestSupport.controller(prefix: "InactiveBorderCostTests")
            controller.settings.workspaceBar.enabled = false
            controller.settings.borders.enabled = true
            controller.settings.borders.inactiveEnabled = inactive
            let monitor = Monitor(
                id: .init(displayId: 815_101), displayId: 815_101,
                frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visibleFrame: .zero,
                hasNotch: false, name: "Border Cost"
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
            let frame = CGRect(x: 10, y: 10, width: 200, height: 150)
            var tokens: [WindowToken] = []
            for index in 0 ..< windows {
                let token = WindowToken(pid: 815_102, windowId: 815_200 + index)
                _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
                controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
                tokens.append(token)
            }
            XCTAssertTrue(controller.workspaceManager.setManagedFocus(tokens[0], in: workspaceId))
            controller.hasStartedServices = true
            var boundsQueries = 0
            controller.borderLiveBoundsProviderForTesting = { _ in
                boundsQueries += 1
                return frame
            }
            controller.axEventHandler.lastSuccessfulWindowSubscriptionIds = tokens.map { UInt32($0.windowId) }
            let reconciler = controller.surfaceReconciler
            reconciler.frameRegistrationsAvailableForTesting = true
            defer {
                controller.hasStartedServices = false
                reconciler.cleanup()
            }
            for _ in 0 ..< 20 {
                reconciler.noteBorderChanged()
                reconciler.reconcileNow()
            }
            let passes = 400
            boundsQueries = 0
            let settled = cpuMicros(passes) {
                reconciler.noteBorderChanged()
                reconciler.reconcileNow()
            }
            let queries = Double(boundsQueries) / Double(passes * 5)
            let tick = cpuMicros(passes) {
                reconciler.reconcileAnimationTick()
            }
            var step = 0
            let moving = cpuMicros(passes) {
                step += 1
                let shifted = frame.offsetBy(dx: CGFloat(step % 100), dy: 0)
                for token in tokens {
                    controller.axManager.confirmFrameWrite(for: token.windowId, frame: shifted)
                }
                reconciler.reconcileAnimationTick()
            }
            let writesOnly = cpuMicros(passes) {
                step += 1
                let shifted = frame.offsetBy(dx: CGFloat(step % 100), dy: 0)
                for token in tokens {
                    controller.axManager.confirmFrameWrite(for: token.windowId, frame: shifted)
                }
            }
            print(
                "BORDERCOST windows=\(windows) inactive=\(inactive) "
                    + "settledCPUMicros=\(settled) tickCPUMicros=\(tick) "
                    + "movingCPUMicros=\(moving) writesOnlyCPUMicros=\(writesOnly) boundsQueries=\(queries) drawn=\(reconciler.inactiveBorders.applied.count)"
            )
        }

        private func cpuMicros(_ passes: Int, _ body: () -> Void) -> String {
            var best = Double.greatestFiniteMagnitude
            for _ in 0 ..< 5 {
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                for _ in 0 ..< passes {
                    body()
                }
                best = min(best, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1000 / Double(passes))
            }
            return String(format: "%.1f", best)
        }
    }
#endif
