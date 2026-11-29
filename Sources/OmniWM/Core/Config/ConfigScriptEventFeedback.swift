// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ConfigScriptEventCause {
    let function: Int

    let excludingSelf: ConfigScriptListenerMask

    init(function: Int, ancestors: ConfigScriptListenerMask) {
        self.function = function
        var next = ancestors
        next.insert(function)
        excludingSelf = next
    }
}

@MainActor
struct ConfigScriptEventFeedback {
    private struct IssuedFocus {
        let id: UInt64
        let token: WindowToken
        let cause: ConfigScriptEventCause
    }

    static let launchLimit = Int(OMNI_CONFIG_COMMAND_LIMIT)
    static let launchQuietPeriod: Duration = .seconds(1)
    typealias LaunchBurst = (last: ContinuousClock.Instant, count: Int)

    private var applying: ConfigScriptEventCause?
    private var priorFocusRequest: UInt64?
    private var deferredFocus: IssuedFocus?
    private var deferredCloses: [WindowHandle: ConfigScriptListenerMask] = [:]
    private var launches: [Int: LaunchBurst] = [:]

    mutating func checkLaunch(
        _ dispatch: ConfigScriptDispatch, from function: Int, at now: ContinuousClock.Instant? = nil
    ) throws(ConfigScriptError) {
        guard dispatch.countsTowardLaunchBurst else { return }
        guard let charged = Self.charge(launches[function], at: now ?? .now) else {
            throw ConfigScriptError(
                line: dispatch.line, message: "Repeated event launches reached the limit of \(Self.launchLimit).",
                source: dispatch.source
            )
        }
        launches[function] = charged
    }

    static func charge(_ burst: LaunchBurst?, at now: ContinuousClock.Instant) -> LaunchBurst? {
        guard let burst, now - burst.last < launchQuietPeriod else { return (now, 1) }
        guard burst.count < launchLimit else { return nil }
        return (now, burst.count + 1)
    }

    mutating func begin(_ cause: ConfigScriptEventCause, controller: WMController) {
        applying = cause
        priorFocusRequest = controller.workspaceManager.focusSessionSnapshot.pendingManagedFocus.requestId
    }

    mutating func end(controller: WMController) {
        let pending = controller.workspaceManager.focusSessionSnapshot.pendingManagedFocus
        if let id = pending.requestId, id != priorFocusRequest, let token = pending.token, let applying {
            deferredFocus = IssuedFocus(id: id, token: token, cause: applying)
        } else if deferredFocus?.id != pending.requestId {
            deferredFocus = nil
        }
        applying = nil
        priorFocusRequest = nil
    }

    mutating func recordClose(_ handle: WindowHandle, outcome: ExternalCommandResult, controller: WMController) {
        guard outcome == .executed, let applying,
              controller.workspaceManager.handle(for: handle.token) === handle else { return }
        deferredCloses[handle, default: []].formUnion(applying.excludingSelf)
    }

    mutating func closeExclusions(token: WindowToken) -> ConfigScriptListenerMask? {
        guard !deferredCloses.isEmpty, let handle = deferredCloses.keys.first(where: { $0.token == token }),
              let issued = deferredCloses.removeValue(forKey: handle) else { return currentExclusions }
        guard var excluded = currentExclusions else { return issued }
        excluded.formUnion(issued)
        return excluded
    }

    var currentExclusions: ConfigScriptListenerMask? {
        applying?.excludingSelf
    }

    mutating func exclusions(
        for kind: ConfigScriptEventKind, argument: borrowing ConfigScriptNativeEvent, controller: WMController
    ) -> ConfigScriptListenerMask? {
        if kind == .windowClose, let token = argument.windowToken {
            return closeExclusions(token: token)
        }
        var mask = exclusions(for: kind, controller: controller)
        if kind == .windowFullscreen,
           let cause = controller.workspaceManager.scriptWindowFullscreenObserver?.windowStates.confirmingFullscreen
        {
            mask = ConfigScriptCallbackQueue.combined(mask, cause.excludingSelf)
        }
        return mask
    }

    mutating func exclusions(for kind: ConfigScriptEventKind, controller: WMController) -> ConfigScriptListenerMask? {
        if let applying { return applying.excludingSelf }
        guard let focus = deferredFocus else { return nil }
        switch kind {
        case .windowActive,
             .workspaceActive,
             .monitorFocused:
            let manager = controller.workspaceManager
            guard manager.focusSessionSnapshot.pendingManagedFocus.requestId != focus.id else { return nil }
            guard manager.nativeManagedFocusToken == focus.token,
                  controller.intentLedger.activeManagedRequest(requestId: focus.id)?.token == focus.token
            else {
                deferredFocus = nil
                return nil
            }
            return focus.cause.excludingSelf
        default:
            return nil
        }
    }
}
