// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost
import QuartzCore

extension ShellWidgetPackage {
    func traceContext(
        _ key: ShellInstanceKey,
        view: String,
        continuing context: ShellFrameTraceContext? = nil
    ) -> ShellFrameTraceContext? {
        guard var trace = context ?? ShellFrameTrace.shared.makeContext(parent: ShellFrameTrace.current) else {
            return nil
        }
        trace.widget = RuntimeTraceLimits.boundedString(name, maxBytes: 128)
        trace.generation = generation
        if let bar = key.bar {
            trace.display = bar.monitor.displayId
            trace.placement = bar.placement == .island ? "island" : "bar"
            trace.slice = bar.island.rawValue
        } else {
            trace.placement = "window"
        }
        trace.view = view
        return trace
    }

    func pacedTimedRender() -> Bool {
        guard let interval else { return true }
        let now = current.seconds
        if let last = lastTimedRender, now >= last,
           (now / interval).rounded(.down) == (last / interval).rounded(.down)
        {
            return false
        }
        lastTimedRender = now
        return true
    }

    func retireStringsIfNeeded(_ script: ShellScript) async {
        guard omni_vm_string_count(script.vm) > Self.stringLimit || omni_vm_string_bytes(script.vm) > Self
            .stringByteLimit
        else {
            return
        }
        omni_vm_reset_strings(script.vm)
        textSizer = ShellTextSizer()
        for (key, instance) in script.instances {
            await renderVisible(key, instance)
        }
    }

    func renderVisible(
        _ key: ShellInstanceKey,
        _ instance: OpaquePointer,
        changed: UInt64? = nil,
        allowed: UInt64 = .max
    ) async {
        guard !closing, let state = states[key] else { return }
        if let changed {
            for view in ShellWidgetView.allCases { state.invalidations[view.rawValue] |= changed }
        }
        let visible = state.window?.visible ?? (state.bar?.surface?.visible != false)
        var shown: UInt8 = 0
        for view in ShellWidgetView.allCases {
            switch key {
            case .bar:
                guard view == .bar || (view == .popout && popout == key) else { continue }
            case .window:
                guard view == .window else { continue }
            }
            let bit: UInt8 = 1 << view.rawValue
            shown |= bit
            let pending = state.invalidations[view.rawValue] & allowed
            if changed != nil {
                let dependencies = state.deps[view.rawValue] | state.backgroundDemand
                guard pending & dependencies != 0 else { continue }
            }
            let drawn = await render(key, instance, view, changed: pending, visible: visible)
            state.failedViews = drawn ? state.failedViews & ~bit : state.failedViews | bit
            if visible { state.invalidations[view.rawValue] &= ~allowed }
        }
        guard state.drawsOldOptions, visible, state.failedViews & shown == 0 else { return }
        state.drawsOldOptions = false
        outbox.drewNewOptions(name: name, generation: generation)
    }

    @discardableResult
    func render(
        _ key: ShellInstanceKey,
        _ instance: OpaquePointer,
        _ view: ShellWidgetView,
        changed: UInt64 = 0,
        visible: Bool = true
    ) async -> Bool {
        guard !closing, let script, script.instances[key] == instance else { return false }
        hydrate(key, instance)
        collectIfNeeded(script.vm)
        let trace = traceContext(key, view: view.traceLabel)
        let tree = ShellTreeKey(instance: key, view: view)
        let admission = omni_instance_begin_update(instance, view.wire, changed, visible)
        guard admission == OMNI_OK else {
            fail(admission, tree: tree)
            return false
        }
        defer { omni_instance_cancel_update(instance, view.wire) }
        var viewFailed = false
        var drawn = true
        while !closing, self.script === script {
            let started = trace == nil ? 0 : CACurrentMediaTime()
            var step = omni_render_step_stats()
            let status = omni_instance_step_update(
                instance, view.wire, Self.renderBudget, &step, &errorBuffer, errorBuffer.count
            )
            recordRenderStep(step, status: status, started: started, trace: trace, vm: script.vm)
            flushMessages(key, instance)
            guard status == OMNI_OK else {
                states[key]?.deps[view.rawValue] = .max
                fail(status, deps: step.render.deps, tree: tree)
                return false
            }
            if step.unit_status != OMNI_OK {
                viewFailed = noteUnitFailure(step.unit_status, of: key)
                drawn = false
            }
            if step.kind == OMNI_RENDER_ASSEMBLE, step.render.changed != 0, let state = states[key] {
                publish(tree, of: instance, state, newText: step.render.new_strings > 0, trace: trace)
            }
            if step.done {
                if viewFailed { reportViewFailure(of: tree) }
                finishRender(tree, step)
                return drawn
            }
            await Task.yield()
        }
        return false
    }

    private func publish(
        _ tree: ShellTreeKey, of instance: OpaquePointer, _ state: InstanceState, newText: Bool,
        trace: ShellFrameTraceContext?
    ) {
        var size = 0
        guard let bytes = omni_instance_output(instance, tree.view.wire, &size) else { return }
        let output = UnsafeRawBufferPointer(start: bytes, count: size)
        state.sequences[tree.view.rawValue] += 1
        let sequence = state.sequences[tree.view.rawValue]
        guard newText else {
            outbox.publish(
                name: name, generation: generation, key: tree, sequence: sequence, output: output, trace: trace
            )
            return
        }
        var shaped: ShellShapedTexts?
        textSizer.sizes(ofNewTextIn: output, shaped: &shaped).withUnsafeBytes { sizes in
            outbox.publish(
                name: name, generation: generation, key: tree, sequence: sequence, output: output,
                textSizes: sizes, shaped: shaped, trace: trace
            )
        }
    }

    private func noteUnitFailure(_ status: omni_status, of key: ShellInstanceKey) -> Bool {
        guard case .window = key else { return false }
        viewFailure = ShellScriptFailure(status: status, message: lastError())
        return true
    }

    private func reportViewFailure(of tree: ShellTreeKey) {
        guard let failure = viewFailure else { return }
        viewFailure = nil
        outbox.fail(name: name, generation: generation, failure: failure, tree: tree)
    }

    private func finishRender(_ tree: ShellTreeKey, _ step: omni_render_step_stats) {
        states[tree.instance]?.deps[tree.view.rawValue] = step.render.deps
        if states[tree.instance]?.backgroundDemand != step.background_deps {
            states[tree.instance]?.backgroundDemand = step.background_deps
            publishBackgroundDemand()
        }
    }

    private func recordRenderStep(
        _ step: omni_render_step_stats,
        status: omni_status,
        started: CFTimeInterval,
        trace: ShellFrameTraceContext?,
        vm: OpaquePointer
    ) {
        if let trace, step.kind != OMNI_RENDER_IDLE {
            ShellFrameTrace.shared.record(.init(
                event: .render,
                context: trace,
                duration: CACurrentMediaTime() - started,
                cpuNs: step.render.cpu_ns,
                encodeCpuNs: step.render.encode_cpu_ns,
                vmBytes: omni_vm_bytes_in_use(vm),
                count: step.kind == OMNI_RENDER_ASSEMBLE ? 0 : 1,
                status: Int(status == OMNI_OK ? step.unit_status.rawValue : status.rawValue),
                detail: "kind=\(step.kind.rawValue) owner=\(step.owner.owner) unit=\(step.unit_id) unit_epoch=\(step.unit_epoch) changed=\(step.render.changed) cpu_includes_encode=true"
            ))
        }
    }

    func publishBackgroundDemand() {
        let demand = states.values.reduce(0) { $0 | $1.backgroundDemand }
        guard demand != publishedBackgroundDemand else { return }
        publishedBackgroundDemand = demand
        outbox.demand(name: name, generation: generation, background: demand)
    }

    func applySettings(_ instance: OpaquePointer) {
        var empty = ShellValueWriter()
        empty.null()
        let value = settings.isEmpty ? empty.bytes : settings
        _ = value.withUnsafeBufferPointer {
            omni_instance_set_value(instance, ShellDataKey.settings.rawValue, $0.baseAddress, $0.count)
        }
    }

    func flushMessages(
        _ key: ShellInstanceKey, _ instance: OpaquePointer, view: ShellWidgetView? = nil, surfaceID: UInt64 = 0
    ) {
        if let script { drainServices(in: script) }
        let message = { (kind: omni_message_kind, index: Int) -> String in
            var length = 0
            guard let text = omni_instance_message(instance, kind, index, &length) else { return "" }
            return String(decoding: UnsafeRawBufferPointer(start: text, count: length), as: UTF8.self)
        }
        let logs = omni_instance_message_count(instance, OMNI_MESSAGE_LOG)
        if logs > 0 {
            log(logs) { message(OMNI_MESSAGE_LOG, $0) }
        }
        let requests = (0 ..< omni_instance_message_count(instance, OMNI_MESSAGE_REQUEST)).map {
            ShellWidgetScriptRequest(
                source: ShellWidgetCommandSource(instance: key, view: view, surfaceID: surfaceID),
                text: message(OMNI_MESSAGE_REQUEST, $0)
            )
        }
        omni_instance_clear_messages(instance)
        if !requests.isEmpty {
            outbox.request(name: name, generation: generation, requests: requests)
        }
    }

    func publishProblems(in script: ShellScript) {
        let revision = omni_vm_problem_revision(script.vm)
        guard revision != publishedProblemRevision else { return }
        publishedProblemRevision = revision
        let problems = ShellVM.problems(in: script.vm)
        guard problems != publishedProblems else { return }
        let added = problems.filter { !publishedProblems.contains($0) }
        if !added.isEmpty { log(added.count) { added[$0] } }
        publishedProblems = problems
        outbox.report(name: name, generation: generation, problems: problems)
    }

    func log(_ count: Int, _ line: (Int) -> String) {
        startLogWindowIfNeeded()
        let allowed = min(count, Self.logLimit - logsInWindow)
        for index in 0 ..< allowed {
            let text = line(index)
            Log.shell.notice("Widget \(self.name): \(text)")
        }
        logsInWindow += allowed
        droppedLogs += count - allowed
    }

    private func startLogWindowIfNeeded() {
        let now = ContinuousClock.now
        guard now - logWindowStart >= Self.logWindow else { return }
        if droppedLogs > 0 {
            Log.shell.notice("Widget \(self.name): dropped \(self.droppedLogs) log lines")
        }
        logWindowStart = now
        logsInWindow = 0
        droppedLogs = 0
    }

    func fail(_ status: omni_status, deps: UInt64 = 0, tree: ShellTreeKey? = nil) {
        outbox.fail(
            name: name,
            generation: generation,
            failure: ShellScriptFailure(status: status, message: lastError()),
            tree: tree,
            deps: deps
        )
    }

    private func collectIfNeeded(_ vm: OpaquePointer) {
        let used = omni_vm_bytes_in_use(vm)
        guard used > liveAfterCollect + (Self.memoryLimit - liveAfterCollect) / 2 else { return }
        omni_vm_collect(vm)
        liveAfterCollect = omni_vm_bytes_in_use(vm)
    }

    func lastError() -> String {
        errorBuffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }
}
