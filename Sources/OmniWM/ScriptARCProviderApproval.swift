// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost
import ScriptARCCounters

@MainActor
package func runScriptARCProviderApproval(in directory: URL) async throws {
    script_arc_install()
    print("route native-control phase R L obj heap wS wU wO oR oL oRV oAV cR cL uR uL bR bL VM")
    for stale in [false, true] {
        let name = stale ? "stale" : "matching"
        let folder = directory.appendingPathComponent(name)
        let package = ShellWidgetPackage(
            name: name, generation: 1, outbox: ShellWidgetOutbox { _ in },
            store: ShellStore(directoryURL: folder)
        )
        do {
            try await package.measureProviderApproval(in: folder, stale: stale)
        } catch {
            await package.close()
            throw error
        }
        await package.close()
    }
}

extension ShellWidgetPackage {
    fileprivate func measureProviderApproval(in folder: URL, stale: Bool) throws {
        let script = try prepareProviderAuditVM()
        let vm = script.vm
        guard let owner = providerOwner("child"), let instance = omni_instance_create(vm) else {
            throw ScriptARCError("Missing provider audit instance")
        }
        defer { omni_instance_destroy(instance) }
        let action = try providerAuditAction(in: instance)
        let allowed = Self.providerAuditConfiguration(folder: folder, stale: false)
        let current = Self.providerAuditConfiguration(folder: folder, stale: stale)
        let identity = ShellProviderIdentity(owner: owner, incarnation: 1)
        var decisions = ShellPermissionDecisions()
        decisions.setProgram(.allowed, for: ShellProviderApproval(key: allowed.approvalKey, sha256: allowed.sha256!))
        permissions.update(decisions: decisions)
        providerConfigurations["child"] = allowed
        precondition(providerInbox.activate(identity, configuration: allowed))
        try measureProviderDelivery(
            identity, action: action, instance: instance, script: script, current: current
        )
        try measureProviderInput(identity, action: action, instance: instance, script: script, accepted: !stale)
    }

    private static func providerAuditConfiguration(folder: URL, stale: Bool) -> ShellProviderConfiguration {
        let principal = ShellWidgetPrincipal(role: .component, name: "child", source: "origin:1/widget/child")
        let key = ShellProviderApproval.Key(
            subject: .saved(principal), command: ["provider"],
            version: stale ? "2.0.0" : "1.0.0", payload: ShellStyleInstaller.digest(Data("fixture payload".utf8))
        )
        return ShellProviderConfiguration(
            widget: "child", instance: "child", folder: folder, options: Data("{}".utf8),
            sha256: ShellStyleInstaller.digest(Data("fixture executable".utf8)), approvalKey: key,
            launchGeneration: ShellProviderLaunchGate.generation(for: folder)
        )
    }

    private func prepareProviderAuditVM() throws -> ShellScript {
        guard let vm = ShellVM.make(memoryLimit: Self.memoryLimit) else { throw ScriptARCError("Provider audit VM") }
        let script = ShellScript(vm: vm)
        self.script = script
        precondition(omni_vm_set_service_generation(vm, services.generation) == OMNI_OK)
        let component = """
        return {
            views = {compact = function()
                return ui.text{text = "Provider", onClick = function(ctx, event)
                    if event.request then
                        assert(omniwm.provider.send("sample", {}, nil, function(result)
                            assert(result.ok == event.accepted)
                            if result.ok then assert(result.value == event.request) end
                            ctx.instance.state.delivered = event.request
                        end))
                    elseif event.delivered then
                        assert(ctx.instance.state.delivered == event.delivered)
                    else
                        assert(ctx.instance.provider.state.sample == event.sample)
                    end
                end}
            end},
        }
        """
        let path = "profile/widgets/child/component.luau"
        precondition(omni_vm_add_module(vm, path, path.utf8.count, component, component.utf8.count) == OMNI_OK)
        let render = "function render() return ui.component{id='child'} end"
        guard omni_vm_load(
            vm, "@profile/widgets/root/init.luau", render, render.utf8.count,
            Self.loadBudget, &errorBuffer, errorBuffer.count
        ) == OMNI_OK else { throw ScriptARCError(lastError()) }
        var config = ShellValueWriter()
        config.array(1)
        config.map(5)
        config.key("id")
        config.string("child")
        config.key("widget")
        config.string("child")
        config.key("enabled")
        config.bool(true)
        config.key("provider")
        config.bool(true)
        config.key("options")
        config.map(0)
        guard config.bytes.withUnsafeBufferPointer({
            omni_vm_configure_components(vm, $0.baseAddress, $0.count, Self.loadBudget, &errorBuffer, errorBuffer.count)
        }) == OMNI_OK else { throw ScriptARCError(lastError()) }
        return script
    }

    private func providerAuditAction(in instance: OpaquePointer) throws -> UInt32 {
        var stats = omni_render_stats()
        guard omni_instance_render(
            instance, OMNI_VIEW_BAR, Self.renderBudget, &stats, &errorBuffer, errorBuffer.count
        ) == OMNI_OK else { throw ScriptARCError(lastError()) }
        var count = 0
        let headerSize = MemoryLayout<omni_wire_header>.stride
        let nodeSize = MemoryLayout<omni_wire_node>.stride
        guard let bytes = omni_instance_output(instance, OMNI_VIEW_BAR, &count), count >= headerSize else {
            throw ScriptARCError("Missing provider audit render")
        }
        let buffer = UnsafeRawBufferPointer(start: bytes, count: count)
        let header = buffer.loadUnaligned(as: omni_wire_header.self)
        guard header.magic == OMNI_WIRE_MAGIC, Int(header.node_count) <= (count - headerSize) / nodeSize else {
            throw ScriptARCError("Invalid provider audit render")
        }
        for index in 0 ..< Int(header.node_count) {
            let node = buffer.loadUnaligned(
                fromByteOffset: headerSize + index * nodeSize,
                as: omni_wire_node.self
            )
            if node.action & OMNI_ACTION_HANDLER != 0 { return node.action }
        }
        throw ScriptARCError("Missing provider audit action")
    }

    private func measureProviderDelivery(
        _ identity: ShellProviderIdentity, action: UInt32, instance: OpaquePointer, script: ShellScript,
        current: ShellProviderConfiguration
    ) throws {
        let allowed = providerConfigurations["child"]
        let accepted = current == allowed
        let initial = providerInbox.takeBatch(now: .zero)
        precondition(initial.count == 1)
        _ = deliverProvider(initial[0], in: script)
        for (index, report) in [false, true].enumerated() {
            let sample = index + 1
            var event = ShellValueWriter()
            event.map(2)
            event.key("request")
            event.number(Double(sample))
            event.key("accepted")
            event.bool(accepted)
            providerConfigurations["child"] = allowed
            try invokeProviderAudit(action, instance: instance, event: event)
            var request = omni_service_request()
            guard omni_vm_next_service(script.vm, &request), request.kind == OMNI_SERVICE_PROVIDER else {
                throw ScriptARCError("Missing provider audit request")
            }
            let id = ShellServiceID(owner: ShellServiceOwner(request.owner), request: request.id)
            precondition(services.register(id) && providerInbox.register(id, identity: identity))
            precondition(providerInbox.post(
                .result(id: "r\(id.request)", ok: true, value: Data(String(sample).utf8), attachments: nil),
                from: identity
            ) == .accepted)
            let batch = providerInbox.takeBatch(now: .zero)
            precondition(batch.count == 1)
            providerConfigurations["child"] = current
            script_arc_follow_timer()
            let delivered = deliverProvider(batch[0], in: script)
            script_arc_finish()
            if report { script_arc_report("provider-delivery", accepted ? "matching" : "stale", 0) }
            precondition(services.activeCount == 0 && delivered)
            var verification = ShellValueWriter()
            verification.map(1)
            verification.key("delivered")
            verification.number(Double(sample))
            try invokeProviderAudit(action, instance: instance, event: verification)
        }
    }

    private func measureProviderInput(
        _ identity: ShellProviderIdentity, action: UInt32, instance: OpaquePointer, script: ShellScript, accepted: Bool
    ) throws {
        for (index, report) in [false, true].enumerated() {
            let sample = index + 1
            precondition(providerInbox.post(
                .state(topic: "sample", value: Data(String(sample).utf8)), from: identity
            ) == .accepted)
            script_arc_follow_timer()
            installProviderStateBeforeAction(action, view: .bar, instance: instance, script: script)
            script_arc_finish()
            if report { script_arc_report("provider-input-flush", accepted ? "matching" : "stale", 0) }
            precondition(providerInbox.takeState(identity, now: .zero) == nil)
            var event = ShellValueWriter()
            event.map(accepted ? 1 : 0)
            if accepted {
                event.key("sample")
                event.number(Double(sample))
            }
            try invokeProviderAudit(action, instance: instance, event: event)
        }
    }

    private func invokeProviderAudit(_ action: UInt32, instance: OpaquePointer, event: ShellValueWriter) throws {
        let status = event.bytes.withUnsafeBufferPointer {
            omni_instance_invoke(
                instance, OMNI_VIEW_BAR, action, 0, $0.baseAddress, $0.count,
                Self.handlerBudget, &errorBuffer, errorBuffer.count, false
            )
        }
        guard status == OMNI_OK else { throw ScriptARCError(lastError()) }
    }
}
