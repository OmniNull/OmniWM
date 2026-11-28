// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Synchronization

@MainActor
struct ConfigScriptLifecycleObservers {
    var application: ConfigScriptEventObservers?
    var sleep: ConfigScriptEventObservers?
    var wake: ConfigScriptEventObservers?
    var theme: ConfigScriptEventObservers?
}

extension ConfigScriptEventObservers {
    func installAppSystem(on controller: WMController, kinds: Set<ConfigScriptEventKind>) {
        let demand = kinds.reduce(UInt8(0)) { $0 | $1.applicationIntakeBit }
        if demand != 0 {
            controller.scriptLifecycleObservers.application = self
            controller.eventIntake.updateScriptApplicationDemand(demand)
        }
        if kinds.contains(.systemSleep) { controller.scriptLifecycleObservers.sleep = self }
        if kinds.contains(.systemWake) { controller.scriptLifecycleObservers.wake = self }
        if kinds.contains(.systemTheme) {
            lastPublishedAppearance = WMController.effectiveAppearanceUsesDarkAqua
            controller.scriptLifecycleObservers.theme = self
        }
    }

    func detachAppSystem(from controller: WMController) {
        if controller.scriptLifecycleObservers.application === self {
            controller.eventIntake.updateScriptApplicationDemand(0)
            controller.scriptLifecycleObservers.application = nil
        }
        if controller.scriptLifecycleObservers.sleep === self { controller.scriptLifecycleObservers.sleep = nil }
        if controller.scriptLifecycleObservers.wake === self { controller.scriptLifecycleObservers.wake = nil }
        if controller.scriptLifecycleObservers.theme === self { controller.scriptLifecycleObservers.theme = nil }
        lastPublishedAppearance = nil
    }

    static func applicationChanged(
        _ event: ApplicationIntakeEvent, identity: ScriptApplicationIntake, controller: WMController
    ) {
        guard identity.registration == controller.eventIntake.scriptApplicationRegistration.load(ordering: .acquiring),
              let observer = controller.scriptLifecycleObservers.application
        else { return }
        observer.publishNative(
            event.scriptKind, .init(name: identity.name, bundleId: identity.bundleId, edge: .missed),
            controller: controller
        )
    }

    static func systemSlept(controller: WMController) {
        publishSystem(.systemSleep, in: &controller.scriptLifecycleObservers.sleep, controller: controller)
    }

    static func systemWoke(controller: WMController) {
        publishSystem(.systemWake, in: &controller.scriptLifecycleObservers.wake, controller: controller)
    }

    private static func publishSystem(
        _ kind: ConfigScriptEventKind,
        in registration: inout ConfigScriptEventObservers?,
        controller: WMController
    ) {
        func publish(_ observer: ConfigScriptEventObservers) {
            observer.publishNative(kind, .init(edge: .missed), controller: controller)
        }
        if let observer = borrowRegistration(&registration, publish) { publish(observer) }
    }
}

extension WMController {
    func noteConfigScriptAppearance(dark: Bool) {
        func publish(_ observer: ConfigScriptEventObservers) {
            guard observer.lastPublishedAppearance != dark else { return }
            observer.lastPublishedAppearance = dark
            observer.publishNative(.systemTheme, .init(edge: .appearance(dark: dark)), controller: self)
        }
        if let observer = ConfigScriptEventObservers.borrowRegistration(&scriptLifecycleObservers.theme, publish) {
            publish(observer)
        }
    }
}
