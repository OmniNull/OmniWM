// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ConfigScriptTimer: Sendable {
    let bit: UInt32
    let reference: UInt32
    let interval: Duration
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
            repeats: timer.repeats, reads: ConfigScriptReads(rawValue: timer.reads)
        )
    }
}

typealias ConfigScriptTimerSleep = @Sendable (Duration) async throws -> Void
typealias ConfigScriptTimerCapture = @MainActor @Sendable (ConfigScriptReads) -> ConfigScriptCapture?
typealias ConfigScriptTimerDelivery = @MainActor @Sendable (
    Result<ConfigScriptInvocation, ConfigScriptError>, ConfigScriptTarget?
) async -> Void

struct ConfigScriptTimerWorkers {
    struct Runtime: Sendable {
        let sleep: ConfigScriptTimerSleep
        let capture: ConfigScriptTimerCapture
        let deliver: ConfigScriptTimerDelivery
    }

    var runtime: Runtime?
    var jobs: [(bit: UInt32, task: Task<Void, Never>)] = []
    var cancelled: UInt32 = 0
    var firing: UInt32 = 0

    mutating func cancel(mask: UInt32) {
        cancelled |= mask
        for job in jobs where mask & ~firing & job.bit != 0 { job.task.cancel() }
    }

    mutating func remove(_ bit: UInt32) {
        cancelled &= ~bit
        firing &= ~bit
        if let index = jobs.firstIndex(where: { $0.bit == bit }) { jobs.remove(at: index) }
    }

    mutating func stop() {
        runtime = nil
        for job in jobs { job.task.cancel() }
    }
}

extension ConfigScriptGeneration {
    func startTimers(
        _ declarations: [ConfigScriptTimer], sleep: @escaping ConfigScriptTimerSleep,
        capture: @escaping ConfigScriptTimerCapture = { _ in nil },
        deliver: @escaping ConfigScriptTimerDelivery
    ) {
        guard canRunTimers else { return }
        timerWorkers.runtime = .init(sleep: sleep, capture: capture, deliver: deliver)
        for timer in declarations { schedule(timer) }
    }

    func schedule(_ timer: ConfigScriptTimer) {
        guard let runtime = timerWorkers.runtime else { return }
        if timerWorkers.jobs.isEmpty { timerWorkers.jobs.reserveCapacity(Int(OMNI_CONFIG_TIMER_LIMIT)) }
        let task = Task {
            await runTimer(timer, sleep: runtime.sleep, capture: runtime.capture, deliver: runtime.deliver)
        }
        timerWorkers.jobs.append((bit: timer.bit, task: task))
    }

    func waitForTimers() async {
        while let next = timerWorkers.jobs.first?.task { await next.value }
    }

    func runTimers(
        _ declarations: [ConfigScriptTimer], sleep: @escaping ConfigScriptTimerSleep,
        capture: @escaping ConfigScriptTimerCapture = { _ in nil },
        deliver: @escaping ConfigScriptTimerDelivery
    ) async {
        startTimers(declarations, sleep: sleep, capture: capture, deliver: deliver)
        await withTaskCancellationHandler {
            await waitForTimers()
        } onCancel: {
            retireTimers()
        }
    }

    private func mayFire(_ timer: ConfigScriptTimer) -> Bool {
        timerWorkers.cancelled & timer.bit == 0 && canRunTimers
    }

    private func runTimer(
        _ timer: ConfigScriptTimer, sleep: ConfigScriptTimerSleep, capture: ConfigScriptTimerCapture,
        deliver: ConfigScriptTimerDelivery
    ) async {
        defer {
            timerWorkers.remove(timer.bit)
            releaseTimer(timer)
        }
        while mayFire(timer) {
            do { try await sleep(timer.interval) } catch { return }
            guard mayFire(timer) else { return }
            let trigger: ConfigScriptCapture?
            if timer.reads.isEmpty {
                trigger = nil
            } else {
                guard let current = await capture(timer.reads), mayFire(timer) else { return }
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
            if !timer.repeats { return }
        }
    }
}
