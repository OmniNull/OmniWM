// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ConfigScriptCallbackQueue {
    func enqueueLaunchDelivery(_ delivery: consuming ConfigScriptLaunchDelivery, controller: WMController) {
        guard !isRetired else { return }
        launchDeliveries.append(consume delivery)
        _ = append(Work(trigger: .launchResult))
        wake(controller)
    }

    func deliverDequeuedLaunch(
        controller: WMController, owner: ConfigScriptController
    ) async {
        let delivery = launchDeliveries.removeFirst()
        defer { owner.launchJobs.delivered(delivery.id) }
        let callback = delivery.callback
        let captured = capture(reads: callback.reads, controller: controller)
        do throws(ConfigScriptError) {
            let invocation = try await generation.invokeLaunchResult(
                reference: callback.reference, result: delivery.result, target: captured.target,
                snapshot: captured.snapshot
            )
            let staged = invocation.launchCaptureMask
            if let commands = (consume invocation).batch {
                try await applyCapturingLaunches(
                    commands, target: captured.target, cause: nil, controller: controller, owner: owner,
                    mask: staged, origin: callback.origin
                )
            }
        } catch {
            report(error, to: owner)
        }
    }
}
