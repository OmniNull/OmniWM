// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost
import ScriptARCCounters

private actor ScriptARCTimerClock {
    private var fired = false

    func next() throws {
        if fired {
            script_arc_finish()
            throw CancellationError()
        }
        fired = true
        script_arc_follow_timer()
    }
}

private actor ScriptARCTimerRetirementClock {
    private var armed = false
    private var observer: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func arm() {
        precondition(!armed && waiter == nil)
        armed = true
    }

    func sleepUntilRetirement() async {
        precondition(armed && waiter == nil)
        armed = false
        await withCheckedContinuation { continuation in
            waiter = continuation
            observer?.resume()
            observer = nil
        }
        script_arc_follow_timer()
    }

    func waitUntilAsleep() async {
        guard waiter == nil else { return }
        await withCheckedContinuation { observer = $0 }
    }

    func releaseWaiter() {
        guard let waiter else { preconditionFailure("The timer did not install its wait") }
        self.waiter = nil
        waiter.resume()
    }
}

private actor ScriptARCTimerReplacementClock {
    private enum Wait {
        case original, replacement, noSuccessor
    }

    private let original: Duration
    private let replacement: Duration
    private var next = Wait.original
    private var observer: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    init(original: Duration, replacement: Duration) {
        self.original = original
        self.replacement = replacement
    }

    func sleep(for duration: Duration) async {
        let wait = next
        switch wait {
        case .original:
            precondition(duration == original)
        case .replacement:
            script_arc_finish()
            precondition(duration == replacement)
        case .noSuccessor:
            preconditionFailure("A successor started before the original wait exited, or after retirement")
        }
        precondition(waiter == nil)
        next = .noSuccessor
        await withCheckedContinuation { continuation in
            waiter = continuation
            observer?.resume()
            observer = nil
        }
        precondition(Task.isCancelled)
        if wait == .original {
            next = .replacement
            script_arc_follow_timer()
        }
    }

    func waitUntilAsleep() async {
        guard waiter == nil else { return }
        await withCheckedContinuation { observer = $0 }
    }

    func releaseWaiter() {
        guard let waiter else { preconditionFailure("The timer did not install its wait") }
        self.waiter = nil
        waiter.resume()
    }
}

extension ConfigScriptGeneration {
    fileprivate func measureTimerEdit(_ function: Int) -> ConfigScriptError? {
        script_arc_follow_timer()
        defer { script_arc_finish() }
        do throws(ConfigScriptError) {
            let invocation = try invoke(function: function, context: ConfigScriptContext())
            precondition(invocation.batch == nil)
            return nil
        } catch {
            return error
        }
    }
}

@MainActor
extension ScriptARCFixture {
    private static let timerAuditInterval = Double(OMNI_CONFIG_TIMER_MINIMUM_SECONDS)
    private static let timerRollbackMessage = "rollback audit timer"

    func timerEvents(in directory: URL) async throws {
        let cases = [
            ("empty", "function() end"),
            ("reads", "function(e) assert(#e.workspaceWindows > 0) end, {reads={'workspaceWindows'}}"),
            ("effect", "function() omniwm.dispatch(omniwm.cmd.focusMonitor('next')) end")
        ]
        script.stop()
        for (name, code) in cases {
            let declaration = "omniwm.timer({everySeconds=\(Self.timerAuditInterval)}, \(code))"
            let control = "timer/" + name
            try await measureTimerFiring(declaration, route: control, control: "native", in: directory, dynamic: false)
            let source = "omniwm.command('Create timer', function() \(declaration) end)"
            try await measureTimerFiring(
                source,
                route: "timer/dynamic-" + name,
                control: control,
                in: directory,
                dynamic: true
            )
        }
        try await timerEdits()
        try await timerReplacement()
    }

    private func measureTimerFiring(
        _ source: String, route: String, control: String, in directory: URL, dynamic: Bool
    ) async throws {
        for report in [false, true] {
            let clock = ScriptARCTimerClock()
            let owner = ConfigScriptController(
                fileURL: directory.appendingPathComponent("init.luau"), settings: controller.settings,
                wmController: controller, timerSleep: { _ in try await clock.next() }, didChangeBindings: { _ in }
            )
            defer { owner.stop() }
            controller.configScript = owner
            let mask = controller.settings.hyperKeyModifiers.carbonMask
            let evaluation = try await loader.evaluate(Data(source.utf8), hyperMask: mask)
            precondition(owner.apply(.init(versions: [:], result: .success(evaluation)), hyperMask: mask))
            if dynamic {
                guard let command = owner.acceptedCommands.first, let queue = owner.callbackQueue else {
                    throw ScriptARCError("Missing dynamic timer creator")
                }
                precondition(controller.enqueueConfigFunction(command.function) == .executed)
                await queue.waitUntilParked()
                await queue.generation.waitForTimers()
            } else {
                await owner.timerWorker!.value
            }
            if let diagnostic = owner.diagnostic { throw ScriptARCError(route + ": " + diagnostic) }
            if report { script_arc_report(route, control, 1) }
        }
    }

    private func timerEdits() async throws {
        let source = """
        local wm = omniwm
        local timer
        wm.command('Edit control', function() end)
        wm.command('Create timer', function()
            timer = wm.timer({afterSeconds=\(Self.timerAuditInterval)}, function()
                wm.dispatch(wm.cmd.focusMonitor('next'))
            end, {reads={'workspaceWindows'}})
        end)
        wm.command('Cancel timer', function() timer.cancel() end)
        wm.command('Refuse timer', function()
            wm.timer({afterSeconds=\(Self.timerAuditInterval)}, function() end)
            error('\(Self.timerRollbackMessage)')
        end)
        """
        for report in [false, true] {
            let mask = controller.settings.hyperKeyModifiers.carbonMask
            let evaluation = try await loader.evaluate(Data(source.utf8), hyperMask: mask)
            guard let generation = evaluation.generation else { throw ScriptARCError("Missing timer edit generation") }
            let clock = ScriptARCTimerRetirementClock()
            await generation.startTimers([], sleep: { _ in await clock.sleepUntilRetirement() }, capture: { _ in
                preconditionFailure("A retired timer captured a snapshot")
            }, deliver: { _, _ in
                preconditionFailure("A retired timer delivered a callback result")
            })
            try await measureTimerEdits(evaluation.namedCommands, generation: generation, clock: clock, report: report)
            await generation.stopTimers()
        }
    }

    private func measureTimerEdits(
        _ commands: [ConfigScriptNamedCommand], generation: ConfigScriptGeneration,
        clock: ScriptARCTimerRetirementClock, report: Bool
    ) async throws {
        for (name, route) in [
            ("Edit control", "timer/edit-control"),
            ("Refuse timer", "timer/refused"),
            ("Create timer", "timer/create"),
            ("Cancel timer", "timer/cancel")
        ] {
            guard let function = commands.first(where: { $0.name == name })?.function else {
                throw ScriptARCError("Missing timer edit: " + name)
            }
            if route == "timer/create" { await clock.arm() }
            if route == "timer/cancel" { await clock.waitUntilAsleep() }
            let diagnostic = await generation.measureTimerEdit(function)
            if route == "timer/refused" {
                precondition(diagnostic?.message.contains(Self.timerRollbackMessage) == true)
                await generation.waitForTimers()
            } else if let diagnostic {
                throw ScriptARCError(route + ": " + diagnostic.message)
            }
            if report { script_arc_report(route, route == "timer/edit-control" ? "native" : "timer/edit-control", 1) }
        }
        await clock.releaseWaiter()
        await generation.waitForTimers()
        script_arc_finish()
        if report { script_arc_report("timer/retire", "timer/cancel", 0) }
    }

    private func timerReplacement() async throws {
        let original = Self.timerAuditInterval
        let replacement = original + original
        let now = ContinuousClock.now
        let source = """
        local wm = omniwm
        local timer
        wm.command('Create timer', function()
            timer = wm.timer({afterSeconds=\(original)}, function()
                wm.dispatch(wm.cmd.focusMonitor('next'))
            end, {reads={'workspaceWindows'}})
        end)
        wm.command('Rearm timer', function() assert(timer.rearm(\(replacement))) end)
        """
        for report in [false, true] {
            let mask = controller.settings.hyperKeyModifiers.carbonMask
            let evaluation = try await loader.evaluate(Data(source.utf8), hyperMask: mask)
            guard let generation = evaluation.generation,
                  let create = evaluation.namedCommands.first(where: { $0.name == "Create timer" })?.function,
                  let rearm = evaluation.namedCommands.first(where: { $0.name == "Rearm timer" })?.function
            else { throw ScriptARCError("Missing timer rearm fixture") }
            let clock = ScriptARCTimerReplacementClock(original: .seconds(original), replacement: .seconds(replacement))
            await generation.startTimers([], sleep: { await clock.sleep(for: $0) }, now: { now }, capture: { _ in
                preconditionFailure("A superseded timer wait captured a snapshot")
            }, deliver: { _, _ in
                preconditionFailure("A superseded timer wait delivered a callback result")
            })
            let creation = try await generation.invoke(function: create, context: .init())
            precondition(creation.batch == nil)
            await clock.waitUntilAsleep()
            if let diagnostic = await generation.measureTimerEdit(rearm) { throw diagnostic }
            if report { script_arc_report("timer/rearm", "timer/edit-control", 1) }
            await clock.releaseWaiter()
            await clock.waitUntilAsleep()
            if report { script_arc_report("timer/replace-wait", "timer/rearm", 0) }
            await generation.stopTimers()
            await clock.releaseWaiter()
            await generation.waitForTimers()
        }
    }
}
