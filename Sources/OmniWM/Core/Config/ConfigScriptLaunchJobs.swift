// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import OmniWMScriptHost
#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

enum ConfigScriptLaunchOrigin {
    case event(Int)
    case chain(ConfigScriptLaunchChain)
}

extension ConfigScriptDispatch {
    var countsTowardLaunchBurst: Bool {
        switch operation {
        case .native(.openApp),
             .native(.runProgram),
             .launchCapture: true
        default: false
        }
    }
}

@MainActor
final class ConfigScriptLaunchChain {
    var burst: ConfigScriptEventFeedback.LaunchBurst?
}

struct ConfigScriptLaunchCallback {
    let reference: UInt32
    let reads: ConfigScriptReads
    let origin: ConfigScriptLaunchOrigin
}

struct ConfigScriptLaunchDelivery {
    let id: UInt64
    let callback: ConfigScriptLaunchCallback
    let result: LauncherCaptureResult
}

@MainActor
struct ConfigScriptLaunchJobs {
    static let limit = Int(OMNI_CONFIG_LAUNCH_JOB_LIMIT)

    struct Job {
        let generation: UInt64
        var callback: ConfigScriptLaunchCallback?
        var task: Task<Void, Never>?
        var handoffPending = true
        var cancellationRequested = false

        var finished: Bool {
            task == nil && !handoffPending && callback == nil
        }
    }

    private var running: [UInt64: Job] = [:]
    private var serial: UInt64 = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var cancellationWaiters: [CheckedContinuation<Void, Never>] = []

    var count: Int {
        running.count
    }

    mutating func reserve(generation: UInt64, callback: ConfigScriptLaunchCallback) -> UInt64 {
        serial &+= 1
        running[serial] = Job(generation: generation, callback: callback)
        return serial
    }

    mutating func attach(_ task: Task<Void, Never>, to id: UInt64) {
        running[id]?.task = task
    }

    mutating func handoff(_ id: UInt64, generation: UInt64?) -> ConfigScriptLaunchCallback? {
        running[id]?.handoffPending = false
        let callback = running[id]?.generation == generation ? running[id]?.callback : nil
        prune(id)
        return callback
    }

    mutating func reaped(_ id: UInt64, emitted: Bool) {
        running[id]?.task = nil
        if !emitted { running[id]?.handoffPending = false }
        prune(id)
        resumeCancellationWaiters()
    }

    mutating func delivered(_ id: UInt64) {
        running[id]?.callback = nil
        prune(id)
    }

    func owns(reference: UInt32, generation: UInt64) -> Bool {
        running.values.contains { $0.generation == generation && $0.callback?.reference == reference }
    }

    mutating func retire(generation: UInt64? = nil) {
        guard !running.isEmpty else { return }
        for id in Array(running.keys) where generation == nil || running[id]?.generation == generation {
            running[id]?.task?.cancel()
            running[id]?.callback = nil
            prune(id)
        }
    }

    mutating func waitForIdle(_ waiter: CheckedContinuation<Void, Never>) {
        if running.isEmpty {
            waiter.resume()
        } else {
            idleWaiters.append(waiter)
        }
    }

    mutating func cancellationRequested(_ id: UInt64) {
        running[id]?.cancellationRequested = true
        resumeCancellationWaiters()
    }

    mutating func waitForCancellation(_ waiter: CheckedContinuation<Void, Never>) {
        cancellationWaiters.append(waiter)
        resumeCancellationWaiters()
    }

    private mutating func resumeCancellationWaiters() {
        guard !cancellationWaiters.isEmpty,
              running.values.allSatisfy({ $0.task == nil || $0.cancellationRequested }) else { return }
        for waiter in cancellationWaiters { waiter.resume() }
        cancellationWaiters.removeAll()
    }

    private mutating func prune(_ id: UInt64) {
        guard running[id]?.finished == true else { return }
        running[id] = nil
        guard running.isEmpty else { return }
        for waiter in idleWaiters { waiter.resume() }
        idleWaiters.removeAll(keepingCapacity: true)
    }
}

extension ConfigScriptController {
    var activeLaunchCount: Int {
        launchJobs.count
    }

    func waitUntilLaunchesIdle() async {
        guard activeLaunchCount != 0 else { return }
        await withCheckedContinuation { launchJobs.waitForIdle($0) }
    }

    func waitForLaunchCancellation() async {
        guard activeLaunchCount != 0 else { return }
        await withCheckedContinuation { launchJobs.waitForCancellation($0) }
    }

    func startCapturingLaunch(
        _ request: borrowing ConfigScriptLaunchCapture, origin: ConfigScriptLaunchOrigin,
        from queue: ConfigScriptCallbackQueue, target: ConfigScriptTarget, controller: WMController
    ) throws(ConfigScriptDispatchRefusal) {
        guard target.sessionID == controller.scriptSession.identity, accepts(queue) else {
            throw ConfigScriptDispatchRefusal(reason: "the callback belongs to an earlier session")
        }
        if let refusal = controller.automationRefusal {
            throw ConfigScriptDispatchRefusal(
                reason: refusal == .ignoredOverview
                    ? "Overview is open" : "automation is disabled"
            )
        }
        guard activeLaunchCount < ConfigScriptLaunchJobs.limit else {
            throw ConfigScriptDispatchRefusal(
                reason: "the capture limit of \(ConfigScriptLaunchJobs.limit) jobs is reached"
            )
        }
        let generation = queue.ruleApplyGeneration
        let id = launchJobs.reserve(
            generation: generation,
            callback: ConfigScriptLaunchCallback(reference: request.reference, reads: request.reads, origin: origin)
        )
        let expiry = launchExpiry?()
        let deadline = DispatchTime.now() + LauncherProcess.captureDeadline
        let task = Task { [weak self, argv = request.argv] in
            let emitted = await LauncherProcess.capture(
                argv, expiry: expiry, deadline: deadline,
                onCancellation: { [weak self] in
                    Task { @MainActor in self?.launchJobs.cancellationRequested(id) }
                },
                onResult: { [weak self] result in
                    Task { @MainActor in self?.completeLaunch(id, generation: generation, with: result) }
                }
            )
            self?.launchJobs.reaped(id, emitted: emitted)
        }
        launchJobs.attach(task, to: id)
    }

    private func completeLaunch(_ id: UInt64, generation: UInt64, with result: consuming LauncherCaptureResult) {
        #if OMNIWM_SCRIPT_ARC_AUDIT
            let measured = auditNextLaunchDelivery
            auditNextLaunchDelivery = false
            if measured { script_arc_begin() }
            defer {
                if measured {
                    script_arc_end()
                    if let worker = acceptedQueue(generation: generation)?.worker {
                        script_arc_follow(unsafeBitCast(worker, to: UnsafeRawPointer.self), false)
                    }
                }
            }
        #endif
        let queue = acceptedQueue(generation: generation)
        guard let callback = launchJobs.handoff(id, generation: queue?.ruleApplyGeneration), let queue else {
            launchJobs.delivered(id)
            return
        }
        guard !queue.isRetired, let controller = wmController else {
            launchJobs.delivered(id)
            Task { await queue.generation.releaseLaunch(reference: callback.reference) }
            return
        }
        queue.enqueueLaunchDelivery(ConfigScriptLaunchDelivery(
            id: id, callback: callback, result: consume result
        ), controller: controller)
    }
}
