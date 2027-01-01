// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import QuartzCore

extension ShellLayerScene {
    struct Submission: Sendable {
        let commands: [ShellLayerCommand]
        let animated: Bool
        let time: CFTimeInterval?
        let trace: ShellFrameTraceContext?
        let completion: (@Sendable () -> Void)?
    }

    func submit(_ commands: [ShellLayerCommand], animated: Bool, completion: (@Sendable () -> Void)? = nil) {
        guard !commands.isEmpty || completion != nil else { return }
        let trace = ShellFrameTrace.current
        ShellFrameTrace.shared.record(.engineSubmit, context: trace)
        let time = clock?()
        guard held == nil else {
            held?.append(Submission(
                commands: commands, animated: animated, time: time, trace: trace, completion: completion
            ))
            return
        }
        Self.engineQueue.async { [self] in
            commit(CollectionOfOne(Submission(
                commands: commands, animated: animated, time: time, trace: trace, completion: completion
            )))
        }
    }

    func holdCommits() {
        if held == nil { held = [] }
    }

    func releaseCommits() {
        guard let submissions = held else { return }
        held = nil
        guard !submissions.isEmpty else { return }
        Self.engineQueue.async { [self] in commit(submissions) }
    }

    private func commit(_ submissions: some Collection<Submission>) {
        defer { submitTime = nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for submission in submissions {
            submitTime = submission.time
            for command in submission.commands {
                apply(command, animated: submission.animated)
            }
            flushPictures()
            flushGlass(animated: submission.animated)
            flushReveals(animated: submission.animated)
            flushPulses()
            flushMarquees()
            flushPixelSnap()
        }
        CATransaction.commit()
        CATransaction.flush()
        if !effects.isEmpty { shaders?.redrawGroups() }
        for submission in submissions {
            submitTime = submission.time
            submission.completion?()
            if submission.trace != nil {
                ShellFrameTrace.shared.commit(submission.trace, time: CACurrentMediaTime())
            }
        }
    }
}
