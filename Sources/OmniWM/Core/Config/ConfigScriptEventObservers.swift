// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct ConfigScriptFocusObservers {
    var workspace: ConfigScriptEventObservers?
    var window: ConfigScriptEventObservers?
    var monitor: ConfigScriptEventObservers?
}

@MainActor
final class ConfigScriptEventObservers {
    private(set) weak var controller: WMController?
    private(set) var kinds: Set<ConfigScriptEventKind>
    private(set) var nativeDemand: NativeDemand = []
    private var subscription: Set<ConfigScriptEventKind>
    private(set) var recipeOrder: Int?
    private let usesSharedHost: Bool
    private var attached = true
    private var additional: [ConfigScriptEventObservers] = []
    private var fanout: Fanout?
    private var synchronousFanout = false
    var applicationRegistrationFloor: UInt64 = 0
    var geometryQueryFloor: UInt64 = 0
    var geometryPressFloor: UInt64 = 0

    private enum Fanout {
        case one(ConfigScriptEventObservers)
        case multiple([ConfigScriptEventKind: [Recipient]])
    }

    private enum Recipient {
        case host
        case other(ConfigScriptEventObservers)
    }

    struct NativeDemand: OptionSet {
        let rawValue: UInt8

        static let monitorAdded = Self(rawValue: 1 << 0)
        static let monitorRemoved = Self(rawValue: 1 << 1)
        static let monitorLayoutChanged = Self(rawValue: 1 << 2)
        static let windowUpdateState = Self(rawValue: 1 << 3)
        static let windowFullscreen = Self(rawValue: 1 << 4)

        init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        init(kinds: Set<ConfigScriptEventKind>) {
            self = []
            if kinds.contains(.monitorAdded) { insert(.monitorAdded) }
            if kinds.contains(.monitorRemoved) { insert(.monitorRemoved) }
            if kinds.contains(.monitorLayoutChanged) { insert(.monitorLayoutChanged) }
            if kinds.contains(.windowUpdateState) { insert(.windowUpdateState) }
            if kinds.contains(.windowFullscreen) { insert(.windowFullscreen) }
        }
    }

    enum Admission {
        case current
        case application(UInt64)
        case geometry(query: UInt64?, press: UInt64?)
    }

    let nativeInput: ConfigScriptEventInput
    private(set) var focusReceiver: ConfigScriptFocusReceiver?
    var windowStates = ConfigScriptObservedWindowStates()
    var geometry = ConfigScriptObservedGeometry()
    var catalogMonitorContext: WorkspaceManager.MonitorResolutionContext?
    var layoutBaseline = ConfigScriptLayoutBaseline.waitingForServices
    var lastPublishedAppearance: Bool?
    private var queue: ConfigScriptCallbackQueue?
    private let deliver: (@MainActor (ConfigScriptEventKind, ConfigScriptEventPayload) -> Void)?

    var hasSynchronousDelivery: Bool {
        deliver != nil || synchronousFanout
    }

    init(
        controller: WMController, kinds: Set<ConfigScriptEventKind>,
        queue: ConfigScriptCallbackQueue? = nil, recipeOrder: Int? = nil,
        deliver: (@MainActor (ConfigScriptEventKind, ConfigScriptEventPayload) -> Void)? = nil
    ) {
        self.controller = controller
        self.kinds = []
        subscription = kinds
        self.recipeOrder = recipeOrder
        usesSharedHost = queue != nil || recipeOrder != nil
        nativeInput = controller.registerConfigEventInput()
        self.queue = queue
        self.deliver = deliver
        if usesSharedHost, let host = nativeInput.sharedHost {
            host.additional.append(self)
            host.updateSubscriptions(on: controller, adding: self)
        } else {
            if usesSharedHost { nativeInput.sharedHost = self }
            updateSubscriptions(on: controller, adding: self)
        }
    }

    func stop() {
        guard attached, let controller else { return }
        attached = false
        queue = nil
        if usesSharedHost, let host = nativeInput.sharedHost {
            host.additional.removeAll { $0 === self }
            host.updateSubscriptions(on: controller, removing: self)
            if host.kinds.isEmpty {
                nativeInput.sharedHost = nil
                host.controller = nil
            } else {
                host.restoreDirectUserDelivery(on: controller)
            }
            if host !== self { self.controller = nil }
        } else {
            updateSubscriptions(on: controller, removing: self)
            self.controller = nil
        }
    }

    static func modeChanged(_ kind: KeyboardModeKind, controller: WMController) {
        publishRegistered(.keybindsSubmap, in: &controller.scriptModeObserver, controller: controller) {
            .init(name: kind == .named ? controller.keyboardModeName ?? kind.rawValue : kind.rawValue)
        }?()
    }

    static func workspaceChanged(_ id: WorkspaceDescriptor.ID?, name: String?, controller: WMController) {
        publishRegistered(.workspaceActive, in: &controller.scriptFocusObservers.workspace, controller: controller) {
            let value: ConfigScriptNativeEvent.ID = if let id { .workspace(id) } else { .none }
            return .init(id: value, name: name)
        }?()
    }

    static func windowChanged(_ token: WindowToken?, controller: WMController) {
        publishRegistered(.windowActive, in: &controller.scriptFocusObservers.window, controller: controller) {
            guard let token else { return .init() }
            var identity = controller.workspaceManager.configWindow(for: token)
            var bundle = identity?.takeBundle()
            if bundle == nil { bundle = controller.appInfoCache.cachedBundleId(for: token.pid) }
            return .init(
                id: .window(token, controller.scriptSession.identity, controller.scriptSession.epoch),
                bundleId: consume bundle
            )
        }?()
    }

    static func monitorChanged(_ id: Monitor.ID?, name: String?, controller: WMController) {
        publishRegistered(.monitorFocused, in: &controller.scriptFocusObservers.monitor, controller: controller) {
            let value: ConfigScriptNativeEvent.ID = if let id { .monitor(id) } else { .none }
            return .init(id: value, name: name)
        }?()
    }

    private static func publishRegistered(
        _ kind: ConfigScriptEventKind, in registration: inout ConfigScriptEventObservers?, controller: WMController,
        event: @MainActor () -> ConfigScriptNativeEvent
    ) -> (@MainActor () -> Void)? {
        guard let registration else { return nil }
        let value = event()
        if registration.fanout != nil {
            if registration.hasSynchronousDelivery {
                return { registration.publishNative(kind, value, controller: controller) }
            }
            registration.publishNative(kind, value, controller: controller)
            return nil
        }
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.eventPublished)
            ConfigScriptLatencyTrace.eventPayloadBuilt()
        #endif
        if let deliver = registration.deliver {
            let payload = value.payload()
            return { deliver(kind, payload) }
        }
        ConfigScriptCallbackQueue.publish(kind, consume value, in: &registration.queue, controller: controller)
        return nil
    }

    func publishNative(_ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent) {
        guard let controller else { return }
        publishNative(kind, consume event, controller: controller)
    }

    func publishNative(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent,
        controller: WMController, admission: Admission = .current
    ) {
        guard fanout == nil else {
            publishSharedNative(kind, consume event, controller: controller, admission: admission)
            return
        }
        guard accepts(admission) else { return }
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.eventPublished)
            ConfigScriptLatencyTrace.eventPayloadBuilt()
        #endif
        if let deliver {
            deliver(kind, event.payload())
        } else {
            ConfigScriptCallbackQueue.publish(kind, consume event, in: &queue, controller: controller)
        }
    }

    private func publishSharedNative(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent,
        controller: WMController, admission: Admission
    ) {
        let value = consume event
        forEachRecipient(of: kind, admission: admission) { observer in
            observer.deliverNative(kind, value, controller: controller)
        }
    }

    private func deliverNative(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent, controller: WMController
    ) {
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.eventPublished)
            ConfigScriptLatencyTrace.eventPayloadBuilt()
        #endif
        if let deliver {
            deliver(kind, event.payload())
        } else {
            ConfigScriptCallbackQueue.publish(kind, consume event, in: &queue, controller: controller)
        }
    }

    func publishNative(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent, in manager: WorkspaceManager
    ) {
        guard fanout == nil else {
            publishSharedNative(kind, consume event, in: manager)
            return
        }
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.eventPublished)
            ConfigScriptLatencyTrace.eventPayloadBuilt()
        #endif
        if let deliver {
            deliver(kind, event.payload())
        } else {
            ConfigScriptCallbackQueue.publish(
                kind, consume event, in: &queue, manager: manager, observer: self
            )
        }
    }

    private func publishSharedNative(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent, in manager: WorkspaceManager
    ) {
        let value = consume event
        forEachRecipient(of: kind) { observer in
            observer.deliverNative(kind, value, in: manager, carrier: self)
        }
    }

    private func deliverNative(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent,
        in manager: WorkspaceManager, carrier: ConfigScriptEventObservers
    ) {
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.eventPublished)
            ConfigScriptLatencyTrace.eventPayloadBuilt()
        #endif
        if let deliver {
            deliver(kind, event.payload())
        } else {
            ConfigScriptCallbackQueue.publish(
                kind, consume event, in: &queue, manager: manager, observer: carrier
            )
        }
    }

    func hasPendingMinimize(_ token: WindowToken, epoch: UInt64) -> Bool {
        guard fanout != nil else { return queue?.hasPendingMinimize(token, epoch: epoch) == true }
        var pending = false
        forEachRecipient(of: .windowMinimize) { observer in
            if !pending, observer.queue?.hasPendingMinimize(token, epoch: epoch) == true { pending = true }
        }
        return pending
    }

    func recordMissedMinimizations(_ count: Int) {
        if fanout != nil {
            forEachRecipient(of: .windowMinimize) { $0.queue?.recordMissedMinimizations(count) }
        } else {
            queue?.recordMissedMinimizations(count)
        }
    }

    func recordMissedEdges(_ count: Int, kind: ConfigScriptEventKind) {
        if fanout != nil {
            forEachRecipient(of: kind) { $0.queue?.recordMissedEdges(count, kind: kind) }
        } else {
            queue?.recordMissedEdges(count, kind: kind)
        }
    }

    func publishTitle(_ title: consuming ConfigScriptWindowTitle, controller: WMController) {
        if fanout != nil {
            let value = consume title
            forEachRecipient(of: .windowTitle) { observer in
                observer.deliverTitle(value, controller: controller)
            }
        } else {
            deliverTitle(consume title, controller: controller)
        }
    }

    private func deliverTitle(_ title: consuming ConfigScriptWindowTitle, controller: WMController) {
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.eventPublished)
            ConfigScriptLatencyTrace.eventPayloadBuilt()
        #endif
        if let deliver {
            let id = ConfigScriptWindowID.string(title.token, session: title.session)
            deliver(.windowTitle, title.payload(id: id))
        } else {
            ConfigScriptCallbackQueue.publishTitle(consume title, in: &queue, controller: controller)
        }
    }
}

extension ConfigScriptEventObservers {
    private func restoreDirectUserDelivery(on controller: WMController) {
        guard case let .one(survivor) = fanout, let script = controller.configScript,
              script.eventObservers === survivor, deliver == nil, survivor.deliver == nil,
              let queue = survivor.queue.take()
        else { return }
        self.queue = queue
        subscription = survivor.subscription
        recipeOrder = nil
        applicationRegistrationFloor = survivor.applicationRegistrationFloor
        geometryQueryFloor = survivor.geometryQueryFloor
        geometryPressFloor = survivor.geometryPressFloor
        attached = true
        additional.removeAll()
        fanout = nil
        synchronousFanout = false
        survivor.attached = false
        survivor.controller = nil
        script.eventObservers = self
    }

    static func orderRecipes(_ observers: [ConfigScriptEventObservers]) {
        guard let host = observers.first?.nativeInput.sharedHost else { return }
        for (index, observer) in observers.enumerated() { observer.recipeOrder = index }
        _ = host.rebuildFanout()
    }

    private func rebuildFanout() -> Set<ConfigScriptEventKind> {
        var desired = attached ? subscription : []
        if additional.isEmpty {
            fanout = nil
            synchronousFanout = false
        } else if !attached, additional.count == 1 {
            let observer = additional[0]
            desired = observer.subscription
            fanout = .one(observer)
            synchronousFanout = observer.deliver != nil
        } else {
            var recipients: [ConfigScriptEventKind: [Recipient]] = [:]
            var ordered = additional
            if attached { ordered.append(self) }
            ordered.sort { ($0.recipeOrder ?? -1) < ($1.recipeOrder ?? -1) }
            for observer in ordered {
                desired.formUnion(observer.subscription)
                let recipient: Recipient = observer === self ? .host : .other(observer)
                for kind in observer.subscription { recipients[kind, default: []].append(recipient) }
            }
            fanout = .multiple(recipients)
            synchronousFanout = additional.contains { $0.deliver != nil }
        }
        return desired
    }

    private func updateSubscriptions(
        on controller: WMController, adding: ConfigScriptEventObservers? = nil,
        removing: ConfigScriptEventObservers? = nil
    ) {
        let desired = rebuildFanout()
        let previous = kinds
        let added = desired.subtracting(previous)
        let removed = previous.subtracting(desired)
        kinds = desired
        nativeDemand = NativeDemand(kinds: desired)
        updateFocus(on: controller, added: added, removed: removed)
        installWindowEdges(on: controller, kinds: added)
        detachWindowEdges(from: controller, kinds: removed)
        installWindowStates(on: controller, added: added)
        detachWindowStates(from: controller, removed: removed)
        updateGeometry(on: controller, previous: previous, adding: adding)
        installTopologyEdges(on: controller, kinds: added)
        detachTopologyEdges(from: controller, kinds: removed)
        updateAppSystem(on: controller, added: added, removed: removed, adding: adding, removing: removing)
        if added.contains(.layoutChanged) { installLayoutObserver(on: controller) }
        if removed.contains(.layoutChanged), controller.scriptLayoutObserver === self {
            controller.scriptLayoutObserver = nil
        }
    }

    private func updateFocus(
        on controller: WMController, added: Set<ConfigScriptEventKind>, removed: Set<ConfigScriptEventKind>
    ) {
        let focus: Set<ConfigScriptEventKind> = [.workspaceActive, .windowActive, .monitorFocused]
        if !added.isDisjoint(with: focus) || !removed.isDisjoint(with: focus) {
            if let focusReceiver { NotificationCenter.default.removeObserver(focusReceiver) }
            let active = kinds.intersection(focus)
            focusReceiver = active.isEmpty ? nil : ConfigScriptFocusReceiver(controller: controller, kinds: active)
        }
        if added.contains(.workspaceActive) { controller.scriptFocusObservers.workspace = self }
        if added.contains(.windowActive) { controller.scriptFocusObservers.window = self }
        if added.contains(.monitorFocused) { controller.scriptFocusObservers.monitor = self }
        if added.contains(.keybindsSubmap) { controller.scriptModeObserver = self }
        if removed.contains(.workspaceActive), controller.scriptFocusObservers.workspace === self {
            controller.scriptFocusObservers.workspace = nil
        }
        if removed.contains(.windowActive), controller.scriptFocusObservers.window === self {
            controller.scriptFocusObservers.window = nil
        }
        if removed.contains(.monitorFocused), controller.scriptFocusObservers.monitor === self {
            controller.scriptFocusObservers.monitor = nil
        }
        if removed.contains(.keybindsSubmap), controller.scriptModeObserver === self {
            controller.scriptModeObserver = nil
        }
    }

    private func forEachRecipient(
        of kind: ConfigScriptEventKind, admission: Admission = .current, _ deliver: (ConfigScriptEventObservers) -> Void
    ) {
        switch fanout {
        case nil:
            if attached, accepts(admission) { deliver(self) }
        case let .one(observer):
            if observer.attached, observer.subscription.contains(kind), observer.accepts(admission) {
                deliver(observer)
            }
        case let .multiple(byKind):
            guard let recipients = byKind[kind] else { return }
            for recipient in recipients {
                let observer = switch recipient {
                case .host: self
                case let .other(observer): observer
                }
                if observer.attached, observer.accepts(admission) { deliver(observer) }
            }
        }
    }

    private func accepts(_ admission: Admission) -> Bool {
        switch admission {
        case .current:
            return true
        case let .application(registration):
            return registration >= applicationRegistrationFloor
        case let .geometry(query, press):
            if let query, query < geometryQueryFloor { return false }
            if let press, press < geometryPressFloor { return false }
            return true
        }
    }

    var subscribesToGeometry: Bool {
        !subscription.isDisjoint(with: [.windowMoved, .windowResized])
    }

    var applicationDemand: UInt8 {
        subscription.reduce(UInt8(0)) { $0 | $1.applicationIntakeBit }
    }
}
