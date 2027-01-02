// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ConfigFocusPolicy: Sendable {
    var bundleId: String?
    var keepAppActiveAfterLastWindow: Bool?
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
                keepAppActiveAfterLastWindow: policy.has_keep ? policy.keep : nil
            ))
            return true
        }
    }
}

extension AXEventHandler {
    func focusPolicy(for pid: pid_t, controller: WMController) -> ConfigFocusPolicy {
        var result = ConfigFocusPolicy()
        guard !controller.scriptFocusPolicies.isEmpty else { return result }
        let bundleId = resolveBundleId(pid)
        for policy in controller.scriptFocusPolicies where policy.bundleId == nil || policy.bundleId == bundleId {
            if result.keepAppActiveAfterLastWindow == nil {
                result.keepAppActiveAfterLastWindow = policy.keepAppActiveAfterLastWindow
            }
        }
        return result
    }
}
