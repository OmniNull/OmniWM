// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@MainActor
struct ConfigScriptLifecycleObservers {
    var application: ConfigScriptEventObservers?
    var sleep: ConfigScriptEventObservers?
    var wake: ConfigScriptEventObservers?
    var theme: ConfigScriptEventObservers?
}

extension ConfigScriptEventObservers {
    func updateAppSystem(
        on controller: WMController, added: Set<ConfigScriptEventKind>, removed: Set<ConfigScriptEventKind>,
        adding: ConfigScriptEventObservers?, removing: ConfigScriptEventObservers?
    ) {
        let demand = kinds.reduce(UInt8(0)) { $0 | $1.applicationIntakeBit }
        if adding?.applicationDemand ?? 0 != 0 {
            controller.scriptLifecycleObservers.application = self
            adding?.applicationRegistrationFloor = controller.eventIntake.updateScriptApplicationDemand(demand)
        } else if removing?.applicationDemand ?? 0 != 0, controller.scriptLifecycleObservers.application === self {
            controller.eventIntake.updateScriptApplicationDemand(demand)
            if demand == 0 { controller.scriptLifecycleObservers.application = nil }
        }
        if added.contains(.systemSleep) { controller.scriptLifecycleObservers.sleep = self }
        if added.contains(.systemWake) { controller.scriptLifecycleObservers.wake = self }
        if added.contains(.systemTheme) {
            lastPublishedAppearance = WMController.effectiveAppearanceUsesDarkAqua
            controller.scriptLifecycleObservers.theme = self
        }
        if removed.contains(.systemSleep), controller.scriptLifecycleObservers.sleep === self {
            controller.scriptLifecycleObservers.sleep = nil
        }
        if removed.contains(.systemWake), controller.scriptLifecycleObservers.wake === self {
            controller.scriptLifecycleObservers.wake = nil
        }
        if removed.contains(.systemTheme), controller.scriptLifecycleObservers.theme === self {
            controller.scriptLifecycleObservers.theme = nil
            lastPublishedAppearance = nil
        }
    }

    static func applicationChanged(
        _ event: ApplicationIntakeEvent, identity: ScriptApplicationIntake, controller: WMController
    ) {
        guard let observer = controller.scriptLifecycleObservers.application else { return }
        observer.publishNative(
            event.scriptKind, .init(name: identity.name, bundleId: identity.bundleId, edge: .missed),
            controller: controller, admission: .application(identity.registration)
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
