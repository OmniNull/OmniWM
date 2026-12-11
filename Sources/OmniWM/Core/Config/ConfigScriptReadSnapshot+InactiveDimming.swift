// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

extension WMController {
    func appendScriptInactiveDimming(reads: ConfigScriptReads, to output: inout ConfigScriptSnapshotWriter) {
        guard reads.contains(.inactiveDimming) else { return }
        output.start(tag: UInt8(OMNI_CONFIG_SECTION_INACTIVE_DIMMING))
        let dimming = settings.borders.inactiveWindowDimming
        var flags = dimming.enabled ? UInt8(OMNI_CONFIG_DIMMING_ENABLED) : 0
        if dimming.direction == .light { flags |= UInt8(OMNI_CONFIG_DIMMING_LIGHT) }
        _ = output.row { $0.flag(flags) && $0.detailValue(dimming.strength.bitPattern) }
        finishScriptList(&output)
    }
}
