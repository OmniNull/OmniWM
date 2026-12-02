// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import ScriptARCCounters

@MainActor
func measureAppAndSystemEvents(in directory: URL) async throws {
    let location = directory.appendingPathComponent("app-system-events")
    let fixture = try ScriptARCFixture(directory: location, snapshotRows: 2)
    defer { fixture.script.stop() }
    try await fixture.measureAppActivation(in: location)
    try await fixture.measureSystemEdges(in: location)
    try await fixture.measureTheme(in: location)
}

@MainActor
extension ScriptARCFixture {
    fileprivate func measureAppActivation(in directory: URL) async throws {
        let intake = controller.eventIntake
        precondition(!controller.hasStartedServices)
        print("app-intake strides=\(MemoryLayout<IntakeEvent>.stride)/\(MemoryLayout<StampedIntakeEvent>.stride)")
        intake.open(sink: controller.eventInterpreter)
        defer { intake.close() }
        try await loadMissingScript(in: directory)
        let activated = ApplicationIntakeEvent.activated(pid: token.pid + 1)
        for route in AppActivationAuditRoute.allCases {
            if route == .listened {
                let queue = try await acceptTitleScript("""
                omniwm.on("app.activated", function(e)
                    assert(e.bundleId == "com.apple.Safari" and e.name == "Safari" and e.missed == 0)
                end, { filter = { bundleId = "com.apple.Safari" } })
                """)
                await queue.waitForAuditPark()
            }
            for report in [false, false, true] {
                let captures = ConfigScriptSnapshot.captures
                precondition(intake.enqueue(.application(.activated(pid: token.pid))))
                measureAppIngress(route, activated, report: report)
                measureAppDrain(route, intake: intake, report: report)
                if route == .listened { try await finishWorker(seed: false) }
                else { precondition(script.callbackQueue == nil) }
                precondition(ConfigScriptSnapshot.captures == captures)
                if report {
                    script_arc_report("app/drain-" + route.rawValue, "app/drain-control", route == .listened ? 1 : 0)
                }
            }
        }
    }

    private func measureAppIngress(
        _ route: AppActivationAuditRoute,
        _ activated: ApplicationIntakeEvent,
        report: Bool
    ) {
        if report { script_arc_begin() }
        let accepted = switch route {
        case .control: EventIntake.post(.application(activated))
        case .dormant:
            EventIntake.postApplication(
                activated,
                bundleId: absentAppEventIdentity(route),
                name: absentAppEventIdentity(route)
            )
        case .listened: EventIntake.postApplication(activated, bundleId: "com.apple.Safari", name: "Safari")
        }
        if report { script_arc_end() }
        precondition(accepted)
        if report { script_arc_report("app/ingress-" + route.rawValue, "app/ingress-control", 0) }
    }

    private func measureAppDrain(_ route: AppActivationAuditRoute, intake: EventIntake, report: Bool) {
        if report { script_arc_begin() }
        intake.drainNow()
        if report { script_arc_end() }
        precondition(!intake.hasPendingEvents)
        if route == .listened { precondition(script.callbackQueue?.hasPendingWork == true) }
    }

    fileprivate func measureSystemEdges(in directory: URL) async throws {
        try await loadMissingScript(in: directory)
        for subscribed in [false, true] {
            if subscribed {
                let queue = try await acceptTitleScript("""
                for _, kind in {"system.sleep", "system.wake"} do
                    omniwm.on(kind, function(e) assert(e.missed == 0) end)
                end
                """)
                await queue.waitForAuditPark()
            }
            let controller = controller
            for kind in SystemAuditEdge.allCases {
                for report in [false, true] {
                    let captures = ConfigScriptSnapshot.captures
                    if report { script_arc_begin() }
                    kind.publish(controller: controller)
                    if report { script_arc_end() }
                    if subscribed {
                        precondition(script.callbackQueue?.hasPendingWork == true)
                        try await finishWorker(seed: false)
                    } else {
                        precondition(script.callbackQueue == nil)
                    }
                    precondition(ConfigScriptSnapshot.captures == captures)
                    if report {
                        let control = "system/\(kind.rawValue)-dormant"
                        let route = subscribed ? "system/\(kind.rawValue)-listened" : control
                        script_arc_report(route, control, subscribed ? 1 : 0)
                    }
                }
            }
        }
    }

    fileprivate func measureTheme(in directory: URL) async throws {
        try await loadMissingScript(in: directory)
        let captures = ConfigScriptSnapshot.captures
        let controller = controller
        let initial = WMController.effectiveAppearanceUsesDarkAqua
        controller.noteConfigScriptAppearance(dark: !initial)
        script_arc_begin()
        controller.noteConfigScriptAppearance(dark: !initial)
        script_arc_end()
        script_arc_report("system/theme-dormant", "native", 0)
        let queue = try await acceptTitleScript("""
        local seen = 0
        omniwm.on("system.theme", function(e)
            seen += 1
            assert(e.theme == (seen == 1 and "\(initial ? "light" : "dark")" or "\(initial ? "dark" : "light")"))
        end)
        """)
        await queue.waitForAuditPark()
        script_arc_begin()
        controller.noteConfigScriptAppearance(dark: initial)
        script_arc_end()
        precondition(queue.isParked && !queue.hasPendingWork)
        script_arc_report("system/theme-unchanged", "system/theme-dormant", 0)
        for dark in [!initial, initial] {
            let report = dark == initial
            if report { script_arc_begin() }
            controller.noteConfigScriptAppearance(dark: dark)
            if report { script_arc_end() }
            precondition(queue.hasPendingWork)
            try await finishWorker(seed: false)
            if report { script_arc_report("system/theme-listened", "system/theme-dormant", 1) }
        }
        precondition(ConfigScriptSnapshot.captures == captures)
    }
}

private enum AppActivationAuditRoute: String, CaseIterable {
    case control, dormant, listened
}

private func absentAppEventIdentity(_ route: AppActivationAuditRoute) -> String? {
    precondition(route == .listened, "Dormant app ingress read a notification field")
    return nil
}

private enum SystemAuditEdge: String, CaseIterable {
    case sleep, wake

    @MainActor
    func publish(controller: WMController) {
        switch self {
        case .sleep: ConfigScriptEventObservers.systemSlept(controller: controller)
        case .wake: ConfigScriptEventObservers.systemWoke(controller: controller)
        }
    }
}

@MainActor
func measureEventFilters(in directory: URL) async throws {
    let location = directory.appendingPathComponent("native-event-filters")
    let fixture = try ScriptARCFixture(directory: location)
    defer { fixture.script.stop() }
    let bundle = "test.omniwm." + UUID().uuidString
    let manager = fixture.controller.workspaceManager
    let token = fixture.otherWindow
    guard let workspace = manager.workspace(for: token), manager.setManagedReplacementMetadata(
        .init(bundleId: bundle, workspaceId: workspace, mode: .tiling, title: "Fixture title"), for: token
    ) else { throw ScriptARCError("Missing owned event filter bundle") }
    print("filter-mask stride=\(MemoryLayout<ConfigScriptListenerMask>.stride)")
    for path in FilterAuditPath.allCases {
        for variant in FilterAuditVariant.allCases {
            try await fixture.measureFilter(path, variant: variant, bundle: bundle)
        }
    }
}

private enum FilterAuditPath: String, CaseIterable {
    case controller, manager, latest, title

    var kind: ConfigScriptEventKind {
        switch self {
        case .controller,
             .manager: .windowOpen
        case .latest: .windowActive
        case .title: .windowTitle
        }
    }

    @MainActor
    func publish(
        token: WindowToken, bundle: String, controller: WMController, observer: ConfigScriptEventObservers
    ) {
        switch self {
        case .controller:
            let session = controller.scriptSession
            observer.publishNative(.windowOpen, .init(
                id: .window(token, session.identity, session.epoch), bundleId: bundle
            ), controller: controller)
        case .manager:
            controller.workspaceManager.publishOpenedWindow(token)
        case .latest:
            ConfigScriptEventObservers.windowChanged(token, controller: controller)
        case .title:
            let session = controller.scriptSession
            observer.publishTitle(ConfigScriptWindowTitle(
                token: token, session: session.identity, epoch: session.epoch, title: "Fixture title",
                bundle: bundle
            ), controller: controller)
        }
    }
}

private enum FilterAuditVariant: String, CaseIterable {
    private static let otherBundle = "test.omniwm.other"
    case control, hit, miss, partial

    @MainActor
    func source(kind: ConfigScriptEventKind, bundle: String) -> String {
        let name = kind.rawValue
        let filter = switch self {
        case .control: ""
        case .hit,
             .partial: ", filter = { bundleId = \"\(bundle)\" }"
        case .miss: ", filter = { bundleId = \"\(Self.otherBundle)\" }"
        }
        let excluded = self == .partial ? """
        for _ = 1, \(UInt64.bitWidth) do
            omniwm.on("workspace.created", function() error("unrelated event") end)
        end
        omniwm.on("\(name)", function() error("excluded listener ran") end,
                  { reads = { "monitors" }, filter = { bundleId = "\(Self.otherBundle)" } })
        """ : ""
        return """
        \(excluded)
        omniwm.on("\(name)", function(e)
            assert(e.bundleId == "\(bundle)" and #e.windows == \(ScriptARCFixture.totalRows) and e.monitors == nil)
        end, { reads = { "windows" }\(filter) })
        """
    }
}

@MainActor
extension ScriptARCFixture {
    fileprivate func measureFilter(_ path: FilterAuditPath, variant: FilterAuditVariant, bundle: String) async throws {
        let queue = try await acceptTitleScript(variant.source(kind: path.kind, bundle: bundle))
        await queue.waitForAuditPark()
        guard let observer = script.eventObservers else { throw ScriptARCError("Missing event filter registration") }
        let controller = controller
        let token = otherWindow
        for report in [false, true] {
            let captures = ConfigScriptSnapshot.captures
            if report { script_arc_begin() }
            path.publish(token: token, bundle: bundle, controller: controller, observer: observer)
            if report { script_arc_end() }
            if variant == .miss {
                precondition(queue.isParked && !queue.hasPendingWork)
            } else {
                precondition(queue.hasPendingWork)
                try await finishWorker(seed: false)
            }
            precondition(ConfigScriptSnapshot.captures - captures == (variant == .miss ? 0 : 1))
            if report {
                script_arc_report(
                    "filter/\(path.rawValue)-\(variant.rawValue)",
                    "filter/\(path.rawValue)-control",
                    variant == .miss ? 0 : 1
                )
            }
        }
    }
}
