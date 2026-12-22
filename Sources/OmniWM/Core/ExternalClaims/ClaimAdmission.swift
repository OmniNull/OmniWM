// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

extension ExternalClaims {
    func intercept(_ event: IntakeEvent) -> Bool {
        switch event {
        case let .cgs(.created(id, _)):
            if let controller { return shouldDeferNewWindow(id, controller: controller) }
        case let .cgs(.frameChanged(id)):
            if let state = windows.frameState(for: id) {
                if state == .returning || state == .waitingForFrame { requestApplication() }
                return true
            }
        case let .cgs(.closed(id)):
            if let token = windows.byID[id] {
                retire(token)
                requestApplication()
            }
        case let .axWindow(.windowDestroyed(pid, ref, _)):
            let token = WindowToken(pid: pid, windowId: ref.windowId)
            if let held = windows.bindings[token]?.ref ?? windows.released[token], sameAXWindowIdentity(ref, held) {
                retire(token)
                requestApplication()
            }
        case let .application(.terminated(pid, _)),
             let .observedApplication(.terminated(pid, _), _):
            for token in Array(windows.byID.values) where token.pid == pid { retire(token) }
            if windows.ownerPIDs.contains(pid) { requestApplication() }
        default:
            break
        }
        return false
    }

    private func shouldDeferNewWindow(_ id: UInt32, controller: WMController) -> Bool {
        guard !windows.ownerPIDs.isEmpty || !screens.bounds.isEmpty || !windows.requested.isEmpty || windows
            .byID[id] != nil,
            Int32(exactly: id) != nil,
            controller.workspaceManager.entry(forWindowId: Int(id)) == nil,
            let info = platform.inventory([id])?[id] else { return false }
        let token = WindowToken(pid: info.pid, windowId: Int(id))
        if windows.requested.contains(token), windows.retired[token] == nil {
            requestApplication()
            return true
        }
        guard windows.released[token] == nil else { return false }
        let owner = hasOwner(token.pid)
        guard owner || isOnClaimedScreen(info.frame) else { return false }
        if windows.bindings[token] == nil {
            hold(token, ref: nil, provisional: !owner)
        }
        return true
    }

    func withhold(
        _ token: WindowToken, axRef: AXWindowRef, frame: CGRect?, fallbackAppKitFrame: CGRect? = nil
    ) -> Bool {
        if let previous = windows.bindings[token]?.ref {
            if sameAXWindowIdentity(previous, axRef) { return true }
            let wasReserved = windows.bindings[token]?.state == .reserved
            retire(token)
            requestApplication()
            guard wasReserved else { return false }
        } else if windows.bindings[token] != nil {
            windows.bindings[token]?.ref = axRef
            requestApplication()
            return true
        }
        guard !windows.ownerPIDs.isEmpty || !screens.bounds.isEmpty || windows.requested.contains(token),
              let id = UInt32(exactly: token.windowId), Int32(exactly: id) != nil,
              controller?.workspaceManager.entry(for: token) == nil else { return false }
        if let released = windows.released[token] {
            if sameAXWindowIdentity(released, axRef) { return false }
            retire(token)
        }
        let owner = hasOwner(token.pid)
        let exact = windows.requested.contains(token) && windows.retired[token] == nil
        guard exact || owner || isOnClaimedScreen(frame, fallbackAppKitFrame: fallbackAppKitFrame) else { return false }
        hold(token, ref: axRef, provisional: !owner && !exact)
        if exact { requestApplication() }
        return true
    }

    @inline(__always)
    func isOnClaimedScreen(_ frame: CGRect?, fallbackAppKitFrame: CGRect? = nil) -> Bool {
        guard !screens.bounds.isEmpty else { return false }
        if let fallbackAppKitFrame, WindowAdmissionGeometryEvidence.usableFrame(frame) == nil {
            guard let usable = WindowAdmissionGeometryEvidence.usableFrame(fallbackAppKitFrame) else { return false }
            return screens.containsCenter(of: usable, inAppKit: true)
        }
        guard let frame else { return false }
        return screens.containsCenter(of: frame)
    }
}
