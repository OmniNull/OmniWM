// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ConfigScriptCallbackQueue {
    func applyTimer(
        _ result: Result<ConfigScriptInvocation, ConfigScriptError>, target: ConfigScriptTarget?,
        controller: WMController,
        owner: ConfigScriptController
    ) async {
        do throws(ConfigScriptError) {
            let invocation = try result.get()
            guard let commands = invocation.batch else { return }
            try await apply(
                commands, target: target ?? controller.configScriptTarget(), cause: nil,
                controller: controller, owner: owner, captureMask: invocation.launchCaptureMask
            )
        } catch {
            report(error, to: owner)
        }
    }

    func report(_ error: ConfigScriptError, to owner: ConfigScriptController) {
        guard !Task.isCancelled else { return }
        if owner.callbackQueue === self {
            owner.reportCallbackError(error)
        } else if owner.acceptsRecipeQueue(self) {
            owner.reportRecipeCallbackError(error, from: self)
        }
    }

    @inline(__always)
    func apply(
        _ commands: [ConfigScriptDispatch], target: ConfigScriptTarget, cause: ConfigScriptEventCause?,
        controller: WMController, owner: ConfigScriptController, captureMask: UInt64 = 0,
        range: Range<Int>? = nil
    ) async throws(ConfigScriptError) {
        switch captureMask {
        case 0: break
        default:
            try await applyCapturingLaunches(
                commands, target: target, cause: cause, controller: controller, owner: owner, mask: captureMask
            )
            return
        }
        for index in range ?? commands.indices {
            let dispatch = commands[index]
            guard !Task.isCancelled, owner.callbackQueue === self || owner.acceptsRecipeQueue(self) else { return }
            if let cause { try feedback.checkLaunch(dispatch, from: cause.function) }
            let outcome: ExternalCommandResult
            if case let .native(.runProgram(arguments)) = dispatch.operation {
                do {
                    outcome = try await controller.startConfigScriptProgram(arguments, target: target)
                } catch {
                    throw ConfigScriptError(
                        line: dispatch.line, message: error.localizedDescription, source: dispatch.source
                    )
                }
            } else if dispatch.isCheckedLayoutEffect {
                try applyCheckedLayout(dispatch, target: target, cause: cause, controller: controller)
                continue
            } else if case let .mark(action) = dispatch.operation {
                try applyMark(action, dispatch: dispatch, target: target, cause: cause, controller: controller)
                continue
            } else if case let .workspace(request) = dispatch.operation {
                try applyWorkspace(request, dispatch: dispatch, target: target, cause: cause, controller: controller)
                continue
            } else if case let .ruleApply(request) = dispatch.operation {
                try await applyRule(request, dispatch: dispatch, target: target, cause: cause, controller: controller)
                continue
            } else {
                let result = performCommand(dispatch.operation, target: target, cause: cause, controller: controller)
                if case let .pending(task) = result {
                    outcome = await task.value
                } else {
                    outcome = result
                }
            }
            guard outcome == .executed || outcome == .noChange else {
                throw ConfigScriptError(
                    line: dispatch.line, message: dispatch.refusalMessage(outcome), source: dispatch.source
                )
            }
        }
    }

    func applyCapturingLaunches(
        _ commands: [ConfigScriptDispatch], target: ConfigScriptTarget, cause: ConfigScriptEventCause?,
        controller: WMController, owner: ConfigScriptController, mask: UInt64 = 0,
        origin: ConfigScriptLaunchOrigin? = nil
    ) async throws(ConfigScriptError) {
        let origin = origin ?? cause.map { .event($0.function) } ?? .chain(ConfigScriptLaunchChain())
        var failure: ConfigScriptError?
        do throws(ConfigScriptError) {
            for index in commands.indices {
                let dispatch = commands[index]
                guard !Task.isCancelled, owner.callbackQueue === self || owner.acceptsRecipeQueue(self) else { break }
                if case let .launchCapture(request) = dispatch.operation {
                    try checkChainedLaunch(dispatch, origin: origin, now: owner.launchBurstNow?() ?? .now)
                    do {
                        try owner.startCapturingLaunch(
                            request, origin: origin, from: self, target: target, controller: controller
                        )
                    } catch {
                        throw ConfigScriptError(
                            line: dispatch.line, message: "launch: \(error.reason).", source: dispatch.source
                        )
                    }
                } else {
                    if cause == nil, dispatch.countsTowardLaunchBurst {
                        try checkChainedLaunch(dispatch, origin: origin, now: owner.launchBurstNow?() ?? .now)
                    }
                    try await applyMixedLaunchEffect(
                        (commands, index), target: target, cause: cause, controller: controller, owner: owner
                    )
                }
            }
        } catch {
            failure = error
        }
        var staged = mask
        var unadmitted: UInt64 = 0
        while staged != 0 {
            let index = staged.trailingZeroBitCount
            let bit = UInt64(1) << index
            staged &= staged - 1
            if case let .launchCapture(request) = commands[index].operation,
               !owner.launchJobs.owns(reference: request.reference, generation: ruleApplyGeneration)
            {
                unadmitted |= bit
            }
        }
        if unadmitted != 0 { await generation.releaseUnadmittedLaunches(in: commands, mask: unadmitted) }
        if let failure { throw failure }
    }

    @inline(never)
    private func applyMixedLaunchEffect(
        _ selection: (commands: [ConfigScriptDispatch], index: Int), target: ConfigScriptTarget,
        cause: ConfigScriptEventCause?, controller: WMController, owner: ConfigScriptController
    ) async throws(ConfigScriptError) {
        try await apply(
            selection.commands, target: target, cause: cause, controller: controller, owner: owner,
            range: selection.index ..< selection.index + 1
        )
    }

    private func checkChainedLaunch(
        _ dispatch: ConfigScriptDispatch, origin: ConfigScriptLaunchOrigin, now: ContinuousClock.Instant
    ) throws(ConfigScriptError) {
        switch origin {
        case let .event(function):
            try feedback.checkLaunch(dispatch, from: function, at: now)
        case let .chain(chain):
            guard let charged = ConfigScriptEventFeedback.charge(chain.burst, at: now) else {
                throw ConfigScriptError(
                    line: dispatch.line,
                    message: "Repeated launches reached the limit of \(ConfigScriptEventFeedback.launchLimit).",
                    source: dispatch.source
                )
            }
            chain.burst = charged
        }
    }

    private func applyMark(
        _ action: borrowing WindowMarkAction, dispatch: borrowing ConfigScriptDispatch,
        target: ConfigScriptTarget, cause: ConfigScriptEventCause?, controller: WMController
    ) throws(ConfigScriptError) {
        if let cause { feedback.begin(cause, controller: controller) }
        defer { if cause != nil { feedback.end(controller: controller) } }
        do {
            _ = try controller.performConfigScriptMark(action, target: target)
        } catch {
            throw ConfigScriptError(
                line: dispatch.line, message: "\(dispatch.displayName): \(error.reason).", source: dispatch.source
            )
        }
    }

    private func applyWorkspace(
        _ request: borrowing ConfigScriptWorkspaceRequest, dispatch: borrowing ConfigScriptDispatch,
        target: ConfigScriptTarget, cause: ConfigScriptEventCause?, controller: WMController
    ) throws(ConfigScriptError) {
        if let cause { feedback.begin(cause, controller: controller) }
        defer { if cause != nil { feedback.end(controller: controller) } }
        do {
            _ = try controller.performConfigScriptWorkspace(request, target: target)
        } catch {
            throw ConfigScriptError(
                line: dispatch.line, message: "\(dispatch.displayName): \(error.reason).", source: dispatch.source
            )
        }
    }

    @inline(never)
    private func applyCheckedLayout(
        _ dispatch: borrowing ConfigScriptDispatch, target: ConfigScriptTarget,
        cause: ConfigScriptEventCause?, controller: WMController
    ) throws(ConfigScriptError) {
        switch dispatch.operation {
        case let .dwindleReplace(replace):
            switch controller.performConfigScriptDwindleReplace(replace, target: target) {
            case .result(.executed),
                 .result(.noChange):
                return
            case let .result(result):
                throw ConfigScriptError(
                    line: dispatch.line, message: dispatch.refusalMessage(result), source: dispatch.source
                )
            case let .refused(refusal):
                throw ConfigScriptError(
                    line: dispatch.line, message: "dwindle replace: \(refusal.reason).", source: dispatch.source
                )
            }
        case let .batch(request):
            try applyBatch(request, dispatch: dispatch, target: target, cause: cause, controller: controller)
        default:
            preconditionFailure("Expected a checked layout effect")
        }
    }

    private func applyBatch(
        _ request: borrowing ConfigScriptBatchRequest, dispatch: borrowing ConfigScriptDispatch,
        target: ConfigScriptTarget, cause: ConfigScriptEventCause?, controller: WMController
    ) throws(ConfigScriptError) {
        if let cause { feedback.begin(cause, controller: controller) }
        defer { if cause != nil { feedback.end(controller: controller) } }
        do {
            _ = try controller.performConfigScriptBatch(request, target: target)
        } catch {
            throw ConfigScriptError(line: dispatch.line, message: "batch \(error.reason).", source: dispatch.source)
        }
    }

    private func performCommand(
        _ operation: borrowing ConfigScriptDispatch.Operation, target: ConfigScriptTarget,
        cause: ConfigScriptEventCause?, controller: WMController
    ) -> ExternalCommandResult {
        guard let cause else { return controller.performConfigScriptDispatch(operation, target: target) }
        feedback.begin(cause, controller: controller)
        let manager = controller.workspaceManager
        let closing: WindowHandle? = if hasCloseListener {
            switch operation {
            case .native(.windowState(.close)): target.token.flatMap { manager.handle(for: $0) }
            case let .window(window) where window.action == .close: manager.handle(for: window.token)
            default: nil
            }
        } else { nil }
        let fullscreen: ConfigScriptEventObservers? = switch operation {
        case .native(.fullscreen(.native)): manager.scriptWindowFullscreenObserver
        default: nil
        }
        let priorGeneration = fullscreen.map { _ in manager.nativeFullscreenTransitionGenerationCounter }
        let outcome = controller.performConfigScriptDispatch(operation, target: target)
        if let fullscreen, let priorGeneration, outcome == .executed {
            fullscreen.recordFullscreenRequest(
                for: target.token, since: priorGeneration, cause: cause,
                issuingGeneration: ruleApplyGeneration, manager: manager
            )
        }
        if let closing { feedback.recordClose(closing, outcome: outcome, controller: controller) }
        feedback.end(controller: controller)
        return outcome
    }
}

extension ConfigScriptDispatch {
    fileprivate var isCheckedLayoutEffect: Bool {
        switch operation {
        case .dwindleReplace,
             .batch: true
        default: false
        }
    }
}
