// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptAppSystemInputTests: XCTestCase {
    private let pid = pid_t.max
    private let app = ConfigScriptEventPayload(
        name: "S4.1 fixture", bundleId: "test.config.events.app", edge: .missed
    )

    func testApplicationIntakePublishesAfterNativeHandlingWithNotificationIdentity() {
        let controller = InputControllerTestSupport.controller(for: self)
        let cases: [(ConfigScriptEventKind, ApplicationIntakeEvent)] = [
            (.appActivated, .activated(pid: pid)),
            (.appDeactivated, .deactivated(pid: pid)),
            (.appHidden, .hidden(pid: pid)),
            (.appShown, .unhidden(pid: pid)),
            (.appLaunched, .launched(pid: pid)),
            (.appQuit, .terminated(pid: pid, frontmostPID: nil))
        ]
        _ = controller.appInfoCache.info(for: pid) { _ in
            .init(name: "Cached display name", bundleId: nil, icon: nil, activationPolicy: .regular)
        }
        XCTAssertTrue(controller.appInfoCache.hasCachedInfo(for: pid))
        var kinds: [ConfigScriptEventKind] = []
        var payloads: [ConfigScriptEventPayload] = []
        let registration = ConfigScriptEventObservers(
            controller: controller,
            kinds: Set(cases.map(\.0))
        ) { kind, payload in
            switch kind {
            case .appQuit: XCTAssertFalse(controller.appInfoCache.hasCachedInfo(for: self.pid))
            case .appHidden: XCTAssertTrue(controller.workspaceManager.isAppHidden(pid: self.pid))
            case .appShown: XCTAssertFalse(controller.workspaceManager.isAppHidden(pid: self.pid))
            default: break
            }
            kinds.append(kind)
            payloads.append(payload)
        }
        let intake = controller.eventIntake
        intake.open(sink: controller.eventInterpreter)
        defer {
            intake.close()
            registration.stop()
        }
        for (kind, event) in cases {
            if kind == .appLaunched {
                XCTAssertTrue(EventIntake.post(EventIntake.observeApplication(
                    event,
                    bundleId: app.bundleId,
                    name: app.name
                )))
            } else {
                XCTAssertTrue(EventIntake.postApplication(event, bundleId: app.bundleId, name: app.name))
            }
        }
        intake.drainNow()
        XCTAssertEqual(kinds, cases.map(\.0))
        XCTAssertEqual(payloads, Array(repeating: app, count: cases.count))
    }

    func testApplicationIntakeReadsOnlyDemandedIdentitiesAndDropsRetiredRegistration() {
        let controller = InputControllerTestSupport.controller(for: self)
        let intake = controller.eventIntake
        intake.open(sink: controller.eventInterpreter)
        defer { intake.close() }
        func unexpectedIdentity() -> String? {
            XCTFail("Read identity for an app event without demand")
            return nil
        }
        func postUnobserved(_ event: ApplicationIntakeEvent) {
            XCTAssertTrue(EventIntake.postApplication(
                event,
                bundleId: unexpectedIdentity(),
                name: unexpectedIdentity()
            ))
        }

        postUnobserved(.activated(pid: pid))
        let kinds: Set<ConfigScriptEventKind> = [.appActivated, .appLaunched]
        let first = ConfigScriptEventObservers(controller: controller, kinds: kinds) { _, _ in
            XCTFail("Delivered a pending app event to a retired registration")
        }
        postUnobserved(.deactivated(pid: pid))
        postUnobserved(.activated(pid: getpid()))
        XCTAssertTrue(EventIntake.postApplication(.activated(pid: pid), bundleId: app.bundleId, name: app.name))
        let deferredLaunch = EventIntake.observeApplication(.launched(pid: pid), bundleId: app.bundleId, name: app.name)
        first.stop()
        var received: [ConfigScriptEventPayload] = []
        let replacement = ConfigScriptEventObservers(controller: controller, kinds: kinds) { _, payload in
            received.append(payload)
        }
        defer { replacement.stop() }
        XCTAssertTrue(EventIntake.post(deferredLaunch))
        intake.drainNow()
        XCTAssertTrue(received.isEmpty)
        XCTAssertTrue(EventIntake.postApplication(.activated(pid: pid), bundleId: app.bundleId, name: app.name))
        intake.drainNow()
        XCTAssertEqual(received, [app])
    }

    func testAQueuedApplicationEventReachesSurvivingRootsAfterARecipeIsReplaced() {
        let controller = InputControllerTestSupport.controller(for: self)
        let intake = controller.eventIntake
        intake.open(sink: controller.eventInterpreter)
        defer { intake.close() }

        let kinds: Set<ConfigScriptEventKind> = [.appActivated]
        let event = ApplicationIntakeEvent.activated(pid: pid)
        var received: [String] = []
        let surviving = ConfigScriptEventObservers(controller: controller, kinds: kinds, recipeOrder: 0) { _, _ in
            received.append("surviving")
        }
        defer { surviving.stop() }
        let old = ConfigScriptEventObservers(controller: controller, kinds: kinds, recipeOrder: 1) { _, _ in
            XCTFail("Delivered an app event to a retired recipe")
        }
        XCTAssertTrue(EventIntake.postApplication(event, bundleId: app.bundleId, name: app.name))
        old.stop()
        let replacement = ConfigScriptEventObservers(controller: controller, kinds: kinds, recipeOrder: 1) { _, _ in
            received.append("replacement")
        }
        defer { replacement.stop() }
        intake.drainNow()
        XCTAssertEqual(received, ["surviving"])

        XCTAssertTrue(EventIntake.postApplication(event, bundleId: app.bundleId, name: app.name))
        intake.drainNow()
        XCTAssertEqual(received, ["surviving", "surviving", "replacement"])

        surviving.stop()
        XCTAssertTrue(EventIntake.postApplication(event, bundleId: app.bundleId, name: app.name))
        intake.drainNow()
        XCTAssertEqual(received, ["surviving", "surviving", "replacement", "replacement"])
    }

    func testSleepAndWakeUseTheirOwnIntakeEdges() {
        let controller = InputControllerTestSupport.controller(for: self)
        let cases: [(ConfigScriptEventKind, IntakeEvent)] = [
            (.systemSleep, .systemSleep), (.systemWake, .systemWake)
        ]
        var received: [ConfigScriptEventKind] = []
        let registration = ConfigScriptEventObservers(
            controller: controller,
            kinds: Set(cases.map(\.0))
        ) { kind, payload in
            XCTAssertEqual(payload, .init(edge: .missed))
            received.append(kind)
        }
        let intake = controller.eventIntake
        intake.open(sink: controller.eventInterpreter)
        defer {
            intake.close()
            registration.stop()
            controller.serviceLifecycleManager.topologyInventory.cancel()
        }
        for (_, event) in cases { XCTAssertTrue(EventIntake.post(event)) }
        intake.drainNow()
        XCTAssertEqual(received, cases.map(\.0))
    }

    func testThemePublishesAfterNativeAppearanceWithAppThemingOff() {
        let controller = InputControllerTestSupport.controller(for: self)
        XCTAssertFalse(controller.settings.appTheming.values.anyEnabled)
        let initial = WMController.effectiveAppearanceUsesDarkAqua
        controller.refreshEffectiveAppearance(dark: initial)
        var observed: [Bool] = []
        let registration = ConfigScriptEventObservers(controller: controller, kinds: [.systemTheme]) { kind, payload in
            XCTAssertEqual(kind, .systemTheme)
            guard case let .appearance(dark) = payload.edge else {
                XCTFail("Missing the new appearance")
                return
            }
            XCTAssertEqual(controller.borderUsesDarkAppearance, dark)
            observed.append(dark)
        }
        XCTAssertTrue(observed.isEmpty)
        controller.refreshEffectiveAppearance(dark: initial)
        XCTAssertTrue(observed.isEmpty)
        controller.refreshEffectiveAppearance(dark: !initial)
        controller.refreshEffectiveAppearance(dark: !initial)
        XCTAssertEqual(observed, [!initial])
        controller.borderUsesDarkAppearance = initial
        controller.refreshEffectiveAppearance(dark: initial)
        XCTAssertEqual(observed, [!initial, initial])
        registration.stop()
        controller.refreshEffectiveAppearance(dark: !initial)
        XCTAssertEqual(observed, [!initial, initial])
    }
}
