// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ConfigScriptTimer: Sendable {
    let bit: UInt32
    let reference: UInt32
    let interval: Duration
    let firstInterval: Duration?
    let repeats: Bool
    var reads: ConfigScriptReads = []

    static func declarations(in resident: OpaquePointer) -> [Self] {
        (0 ..< UInt32(OMNI_CONFIG_TIMER_LIMIT)).compactMap { at($0, in: resident) }
    }

    static func at(_ slot: UInt32, in resident: OpaquePointer) -> Self? {
        guard let timer = omni_config_timer_at(resident, slot)?.pointee else { return nil }
        return Self(
            bit: UInt32(1) << slot,
            reference: timer.callback_id,
            interval: .seconds(timer.seconds),
            firstInterval: timer.first_seconds == 0 ? nil : .seconds(timer.first_seconds),
            repeats: timer.repeats, reads: ConfigScriptReads(rawValue: timer.reads)
        )
    }
}

typealias ConfigScriptTimerSleep = @Sendable (Duration) async throws -> Void
typealias ConfigScriptTimerNow = @Sendable () -> ContinuousClock.Instant
typealias ConfigScriptTimerCapture = @MainActor @Sendable (ConfigScriptReads) -> ConfigScriptCapture?
typealias ConfigScriptTimerDelivery = @MainActor @Sendable (
    Result<ConfigScriptInvocation, ConfigScriptError>, ConfigScriptTarget?
) async -> Void

struct ConfigScriptTimerWorkers: ~Copyable {
    struct Runtime: Sendable {
        let sleep: ConfigScriptTimerSleep
        let capture: ConfigScriptTimerCapture
        let deliver: ConfigScriptTimerDelivery
    }

    struct Arm: Sendable {
        let serial: UInt64
        let deadline: ContinuousClock.Instant
    }

    struct Job {
        let bit: UInt32
        var task: Task<Void, Never>
        var nextArm: Arm?
    }

    var runtime: Runtime?
    var now: ConfigScriptTimerNow?
    var jobs: [Job] = []
    var cancelled: UInt32 = 0
    var firing: UInt32 = 0
    private var armed: UInt32 = 0
    private var serial: UInt64 = 0

    mutating func cancel(mask: UInt32) {
        cancelled |= mask
        for job in jobs where mask & ~firing & job.bit != 0 { job.task.cancel() }
    }

    mutating func remove(_ bit: UInt32) {
        cancelled &= ~bit
        firing &= ~bit
        armed &= ~bit
        if let index = jobs.firstIndex(where: { $0.bit == bit }) { jobs.remove(at: index) }
    }

    mutating func stop() {
        runtime = nil
        now = nil
        for job in jobs { job.task.cancel() }
    }

    func index(of bit: UInt32) -> Int? {
        jobs.firstIndex { $0.bit == bit }
    }

    mutating func newArm(deadline: ContinuousClock.Instant) -> Arm {
        serial &+= 1
        return Arm(serial: serial, deadline: deadline)
    }

    mutating func replaceArm(_ bit: UInt32, with arm: Arm) {
        guard let index = index(of: bit), cancelled & bit == 0 else { return }
        jobs[index].nextArm = arm
        armed |= bit
        if firing & bit == 0 { jobs[index].task.cancel() }
    }

    func hasNextArm(_ bit: UInt32) -> Bool {
        armed & bit != 0
    }

    func wasSuperseded(_ bit: UInt32, after arm: Arm?) -> Bool {
        guard hasNextArm(bit), let index = index(of: bit) else { return false }
        return jobs[index].nextArm?.serial != arm?.serial
    }

    func waitDuration(for arm: Arm?, interval: Duration) -> Duration {
        guard let arm, let now else { return interval }
        return now().duration(to: arm.deadline)
    }

    mutating func takeArm(_ bit: UInt32) -> Arm? {
        guard hasNextArm(bit), let index = index(of: bit) else { return nil }
        armed &= ~bit
        return jobs[index].nextArm.take()
    }
}

extension ConfigScriptGeneration {
    func startTimers(
        _ declarations: [ConfigScriptTimer], sleep: @escaping ConfigScriptTimerSleep,
        now: @escaping ConfigScriptTimerNow = { ContinuousClock().now },
        capture: @escaping ConfigScriptTimerCapture = { _ in nil },
        deliver: @escaping ConfigScriptTimerDelivery
    ) {
        guard canRunTimers else { return }
        timerWorkers.runtime = .init(sleep: sleep, capture: capture, deliver: deliver)
        timerWorkers.now = now
        for timer in declarations { schedule(timer) }
    }

    func schedule(_ timer: ConfigScriptTimer, arm: ConfigScriptTimerWorkers.Arm? = nil, replacing: Int? = nil) {
        guard let runtime = timerWorkers.runtime else { return }
        if timerWorkers.jobs.isEmpty { timerWorkers.jobs.reserveCapacity(Int(OMNI_CONFIG_TIMER_LIMIT)) }
        let task = Task {
            await runTimer(
                timer, arm: arm, sleep: runtime.sleep, capture: runtime.capture, deliver: runtime.deliver
            )
        }
        if let replacing {
            timerWorkers.jobs[replacing].task = task
        } else {
            timerWorkers.jobs.append(.init(bit: timer.bit, task: task))
        }
    }

    func waitForTimers() async {
        while let next = timerWorkers.jobs.first?.task { await next.value }
    }

    func runTimers(
        _ declarations: [ConfigScriptTimer], sleep: @escaping ConfigScriptTimerSleep,
        now: @escaping ConfigScriptTimerNow = { ContinuousClock().now },
        capture: @escaping ConfigScriptTimerCapture = { _ in nil },
        deliver: @escaping ConfigScriptTimerDelivery
    ) async {
        startTimers(declarations, sleep: sleep, now: now, capture: capture, deliver: deliver)
        await withTaskCancellationHandler {
            await waitForTimers()
        } onCancel: {
            retireTimers()
        }
    }

    private func mayFire(_ timer: ConfigScriptTimer, arm: ConfigScriptTimerWorkers.Arm?) -> Bool {
        canRunTimers && timerWorkers.cancelled & timer.bit == 0 && !timerWorkers.wasSuperseded(timer.bit, after: arm)
    }

    private func finishWait(_ timer: ConfigScriptTimer) {
        if timerWorkers.hasNextArm(timer.bit), timerGenerationActive, timerWorkers.cancelled & timer.bit == 0,
           let arm = timerWorkers.takeArm(timer.bit), let index = timerWorkers.index(of: timer.bit)
        {
            schedule(timer, arm: arm, replacing: index)
            return
        }
        timerWorkers.remove(timer.bit)
        releaseTimer(timer)
    }

    private func runTimer(
        _ timer: ConfigScriptTimer, arm: ConfigScriptTimerWorkers.Arm?, sleep: ConfigScriptTimerSleep,
        capture: ConfigScriptTimerCapture, deliver: ConfigScriptTimerDelivery
    ) async {
        defer { finishWait(timer) }
        var initialArm = arm
        var firstInterval = timer.firstInterval
        while canRunTimers, timerWorkers.cancelled & timer.bit == 0 {
            let arm = timerWorkers.takeArm(timer.bit) ?? initialArm.take()
            let ordinaryInterval = firstInterval.take() ?? timer.interval
            let delay = timerWorkers.waitDuration(for: arm, interval: ordinaryInterval)
            do {
                if delay > .zero { try await sleep(delay) }
            } catch { return }
            guard mayFire(timer, arm: arm) else { return }
            let trigger: ConfigScriptCapture?
            if timer.reads.isEmpty {
                trigger = nil
            } else {
                guard let current = await capture(timer.reads), mayFire(timer, arm: arm) else { return }
                trigger = current
            }
            timerWorkers.firing |= timer.bit
            do {
                let invocation = if let trigger {
                    try invoke(
                        reference: timer.reference,
                        input: .context(trigger.target.context),
                        snapshot: trigger.snapshot
                    )
                } else {
                    try invoke(reference: timer.reference, input: .timer)
                }
                if invocation.batch != nil { await deliver(.success(invocation), trigger?.target) }
            } catch {
                await deliver(.failure(error), trigger?.target)
            }
            timerWorkers.firing &= ~timer.bit
            if !timer.repeats && !timerWorkers.hasNextArm(timer.bit) { return }
        }
    }
}
