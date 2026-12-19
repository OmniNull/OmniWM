// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

extension ShellLayerScene {
    func submit(
        _ commands: [ShellLayerCommand],
        animated: Bool,
        hold: ShellHostCommit.Hold = .none,
        completion: (@Sendable () -> Void)? = nil
    ) {
        guard !commands.isEmpty || completion != nil else { return }
        let trace = ShellFrameTrace.current
        ShellFrameTrace.shared.record(.engineSubmit, context: trace)
        let time = clock?()
        let work: @Sendable (CFTimeInterval?) -> Void = { [self] batch in
            submitTime = time ?? batch
            defer { submitTime = nil }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for command in commands {
                apply(command, animated: animated)
            }
            flushGlass(animated: animated)
            flushReveals(animated: animated)
            flushPulses()
            flushMarquees()
            flushPixelSnap()
            CATransaction.commit()
            CATransaction.flush()
            if !effects.isEmpty { shaders?.redrawGroups() }
            completion?()
            if trace != nil {
                ShellFrameTrace.shared.commit(trace, time: CACurrentMediaTime())
            }
        }
        ShellHostCommit.route(self, hold: hold, work)
    }
}
