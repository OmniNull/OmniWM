// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ConfigFocusPolicy: Sendable {
    var topmost: Bool?
}

extension ConfigScriptStage {
    static var focusCallback: omni_config_focus_callback {
        { context, pointer in
            guard let context, let pointer else { return false }
            let policy = pointer.pointee
            let stage = context.assumingMemoryBound(to: ConfigScriptStage.self)
            stage.pointee.focusPolicies.append(ConfigFocusPolicy(
                topmost: policy.has_fallback ? policy.topmost : nil
            ))
            return true
        }
    }
}

extension WMController {
    var usesTopmostFocus: Bool {
        for policy in scriptFocusPolicies {
            if let topmost = policy.topmost { return topmost }
        }
        return false
    }
}
