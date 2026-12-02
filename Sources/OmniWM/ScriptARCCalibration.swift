// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import ScriptARCCounters

private final class ScriptARCObject {}

@inline(never)
private func exerciseScriptARCHooks() {
    let marker = NSString(string: "script arc calibration")
    let object = Unmanaged.passRetained(ScriptARCObject())
    let multipleReferences: UInt32 = 3
    script_arc_calibration_calls(object.toOpaque(), Unmanaged.passUnretained(marker).toOpaque(), multipleReferences)
    object.release()
}

extension ConfigScriptGeneration {
    fileprivate func calibrateScriptARCExecutor() {
        exerciseScriptARCHooks()
        script_arc_config_return()
    }
}

@MainActor
func calibrateScriptARC() async {
    script_arc_begin()
    exerciseScriptARCHooks()
    script_arc_end()
    let generation = ConfigScriptLoader().makeGeneration()
    let task = Task { @MainActor in
        exerciseScriptARCHooks()
        await generation.calibrateScriptARCExecutor()
        exerciseScriptARCHooks()
    }
    script_arc_follow(unsafeBitCast(task, to: UnsafeRawPointer.self), false)
    await task.value
    script_arc_finish()
    script_arc_check_calibration()
}
