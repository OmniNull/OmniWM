// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ConfigFocusPolicy: Sendable {
    var bundleId: String?
    let keepsAppActiveAfterLastWindow: Bool
}

extension ConfigScriptStage {
    static var focusCallback: omni_config_focus_callback {
        { context, pointer in
            guard let context, let pointer else { return false }
            let policy = pointer.pointee
            let bundle = policy.bundle_id
            let stage = context.assumingMemoryBound(to: ConfigScriptStage.self)
            stage.pointee.focusPolicies.append(ConfigFocusPolicy(
                bundleId: bundle.data.map {
                    String(decoding: UnsafeRawBufferPointer(start: $0, count: bundle.length), as: UTF8.self)
                },
                keepsAppActiveAfterLastWindow: policy.keep
            ))
            return true
        }
    }
}

extension AXEventHandler {
    func keepsAppActiveAfterLastWindow(_ pid: pid_t, policies: [ConfigFocusPolicy]) -> Bool {
        guard let first = policies.first else { return false }
        guard first.bundleId != nil else { return first.keepsAppActiveAfterLastWindow }
        let bundleId = resolveBundleId(pid)
        return policies.first { $0.bundleId == nil || $0.bundleId == bundleId }?.keepsAppActiveAfterLastWindow == true
    }
}
