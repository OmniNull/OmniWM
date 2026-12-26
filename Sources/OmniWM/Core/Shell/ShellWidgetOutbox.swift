// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import OmniWMScriptHost
import Synchronization

struct ShellWidgetCommandSource: Equatable, Sendable {
    let instance: ShellInstanceKey
    var view: ShellWidgetView?
    var surfaceID: UInt64 = 0

    var treeKey: ShellTreeKey? {
        view.map { ShellTreeKey(instance: instance, view: $0) }
    }
}

struct ShellWidgetScriptRequest: Equatable, Sendable {
    enum Kind: Sendable { case run, flexCommand }

    let source: ShellWidgetCommandSource?
    let text: String
    var owner: ShellServiceOwner?
    var kind = Kind.run
}

struct ShellWidgetFlexCommand: Equatable, Sendable {
    let name: String
}

final class ShellWidgetOutbox: Sendable {
    static let flexCommandLimit = 8

    private struct InvocationKey: Hashable {
        let name: String
        let generation: Int
    }

    private struct State {
        var pending: [String: ShellWidgetDelivery] = [:]
        var scheduled = false
        var invoking: [InvocationKey: ShellWidgetDelivery] = [:]
    }

    private let state = Mutex(State())
    private let problems: @MainActor @Sendable (String, Int, [String]) -> Void
    private let drain: @MainActor @Sendable ([String: ShellWidgetDelivery]) -> Void

    init(
        problems: @escaping @MainActor @Sendable (String, Int, [String]) -> Void = { _, _, _ in },
        drain: @escaping @MainActor @Sendable ([String: ShellWidgetDelivery]) -> Void
    ) {
        self.problems = problems
        self.drain = drain
    }

    func report(name: String, generation: Int, problems: [String]) {
        DispatchQueue.main.async { self.problems(name, generation, problems) }
    }

    func publish(
        name: String,
        generation: Int,
        key: ShellTreeKey,
        sequence: Int,
        output: UnsafeRawBufferPointer,
        textSizes: UnsafeRawBufferPointer = .init(start: nil, count: 0),
        shaped: ShellShapedTexts? = nil,
        trace: ShellFrameTraceContext? = nil
    ) {
        let header = output.loadUnaligned(as: omni_wire_header.self)
        let nodeBytes = MemoryLayout<omni_wire_header>.stride
            + Int(header.node_count) * MemoryLayout<omni_wire_node>.stride
        guard header.magic == OMNI_WIRE_MAGIC, nodeBytes <= output.count else { return }
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                if delivery.epoch != Int(header.epoch) {
                    delivery.epoch = Int(header.epoch)
                    delivery.trees.removeAll()
                    delivery.strings.removeAll()
                    delivery.stringCount = 0
                    delivery.shaped = nil
                }
                let tree = ShellWidgetDelivery.Tree(
                    nodes: Array(output[0 ..< nodeBytes]), sequence: sequence, trace: trace
                )
                if let previous = delivery.trees.updateValue(tree, forKey: key)?.trace {
                    ShellFrameTrace.shared.record(.coalesced, context: previous)
                }
                if delivery.failures != nil { delivery.failedTrees[key] = nil }
                delivery.strings.append(contentsOf: output[nodeBytes...])
                delivery.stringCount += Int(header.string_count)
                if !textSizes.isEmpty {
                    delivery.strings.append(contentsOf: textSizes)
                    delivery.stringCount += textSizes.count / MemoryLayout<ShellTextSize>.stride
                }
                delivery.add(shaped)
            }
        }
        if needsDelivery {
            deliver()
        }
    }

    func demand(name: String, generation: Int, background: UInt64) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.backgroundDemand = background
            }
        }
        if needsDelivery { deliver() }
    }

    func drewNewOptions(name: String, generation: Int) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.drewNewOptions = true
            }
        }
        if needsDelivery { deliver() }
    }

    func reload(name: String, generation: Int) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.reload = true
            }
        }
        if needsDelivery { deliver() }
    }

    func request(name: String, generation: Int, requests: [ShellWidgetScriptRequest]) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.updateEffects { $0.commands.append(contentsOf: requests) }
            }
        }
        if needsDelivery {
            deliver()
        }
    }

    func canStageFlexCommand(name: String, generation: Int) -> Bool {
        state.withLock { state in
            guard let index = state.pending.index(forKey: name) else { return true }
            let previous = state.pending.values[index].generation
            if previous != generation { return previous < generation }
            let count = state.pending.values[index].effects?.commands.count { $0.kind == .flexCommand } ?? 0
            return count < Self.flexCommandLimit
        }
    }

    func stageFlexCommand(
        _ command: ShellWidgetFlexCommand, source: ShellWidgetCommandSource, name: String, generation: Int
    ) {
        state.withLock { state in
            let key = InvocationKey(name: name, generation: generation)
            state.invoking[key]?.updateEffects {
                $0.commands.append(.init(source: source, text: command.name, kind: .flexCommand))
            }
        }
    }

    func configure(name: String, generation: Int, requests: [ShellConfigurationRequest]) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.configurationRequests += requests
            }
        }
        if needsDelivery { deliver() }
    }

    func desktop(name: String, generation: Int, request: ShellDesktopSubmission) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.updateServiceEffects { $0.desktop.append(request) }
            }
        }
        if needsDelivery { deliver() }
    }

    func window(name: String, generation: Int, request: ShellWindowRequest) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.windowRequests.append(request)
            }
        }
        if needsDelivery { deliver() }
    }

    func cancelWindow(name: String, generation: Int, id: ShellServiceID) {
        state.withLock { state in
            if state.pending[name]?.generation == generation {
                state.pending[name]?.windowRequests.removeAll { $0.id == id }
            }
            let key = InvocationKey(name: name, generation: generation)
            state.invoking[key]?.windowRequests.removeAll { $0.id == id }
        }
    }

    func networkApproval(name: String, generation: Int, approval: ShellNetworkApproval) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.updateServiceEffects { $0.network.append(approval) }
            }
        }
        if needsDelivery { deliver() }
    }

    func providerApproval(name: String, generation: Int, approval: ShellProviderApproval) {
        let needsDelivery = state.withLock { state in
            Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.updateServiceEffects { effects in
                    if !effects.providers.contains(approval) { effects.providers.append(approval) }
                }
            }
        }
        if needsDelivery { deliver() }
    }

    func cancelDesktop(name: String, generation: Int, id: ShellServiceID) {
        state.withLock { state in
            if state.pending[name]?.generation == generation {
                state.pending[name]?.cancelDesktop(id)
            }
            let key = InvocationKey(name: name, generation: generation)
            state.invoking[key]?.cancelDesktop(id)
        }
    }

    func cancelConfiguration(name: String, generation: Int, id: ShellServiceID) {
        state.withLock { state in
            if state.pending[name]?.generation == generation {
                state.pending[name]?.configurationRequests.removeAll { $0.id == id }
            }
            let key = InvocationKey(name: name, generation: generation)
            state.invoking[key]?.configurationRequests.removeAll { $0.id == id }
        }
    }

    func fail(
        name: String, generation: Int, failure: ShellScriptFailure, tree: ShellTreeKey? = nil, deps: UInt64 = 0
    ) {
        let needsDelivery = state.withLock { state in
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                delivery.fail(failure, tree: tree, deps: deps)
            }
        }
        if needsDelivery {
            deliver()
        }
    }

    func beginInvoke(name: String, generation: Int) {
        state.withLock { state in
            state
                .invoking[InvocationKey(name: name, generation: generation)] =
                ShellWidgetDelivery(generation: generation)
        }
    }

    func finishInvoke(name: String, generation: Int, key: ShellTreeKey, invocationID: UInt64, failed: Bool) {
        let needsDelivery = state.withLock { state in
            guard var staged = state.invoking.removeValue(forKey: InvocationKey(name: name, generation: generation))
            else {
                return false
            }
            return Self.update(name: name, generation: generation, in: &state) { delivery in
                staged.acknowledgements[key] = ShellWidgetDelivery.Acknowledgement(
                    invocationID: invocationID, failed: failed || staged.failures != nil,
                    changed: staged.trees[key] != nil
                )
                Self.merge(staged, into: &delivery)
            }
        }
        if needsDelivery { deliver() }
    }

    private static func merge(_ next: ShellWidgetDelivery, into delivery: inout ShellWidgetDelivery) {
        if !next.trees.isEmpty {
            if delivery.epoch != next.epoch {
                delivery.epoch = next.epoch
                delivery.trees.removeAll()
                delivery.strings.removeAll()
                delivery.stringCount = 0
                delivery.shaped = nil
            }
            for (key, tree) in next.trees {
                if let previous = delivery.trees[key]?.trace {
                    ShellFrameTrace.shared.record(.coalesced, context: previous)
                }
                delivery.trees[key] = tree
            }
            delivery.strings.append(contentsOf: next.strings)
            delivery.stringCount += next.stringCount
            delivery.add(next.shaped)
        }
        for (key, acknowledgement) in next.acknowledgements
            where acknowledgement.invocationID > (delivery.acknowledgements[key]?.invocationID ?? 0)
        {
            delivery.acknowledgements[key] = acknowledgement
        }
        delivery.takeFailures(of: next)
        delivery.backgroundDemand = next.backgroundDemand ?? delivery.backgroundDemand
        delivery.reload = delivery.reload || next.reload
        delivery.drewNewOptions = delivery.drewNewOptions || next.drewNewOptions
        delivery.configurationRequests += next.configurationRequests
        delivery.windowRequests += next.windowRequests
        if let effects = next.effects {
            if delivery.effects == nil { delivery.effects = effects }
            else { delivery.effects?.append(effects) }
        }
    }

    private static func update(
        name: String,
        generation: Int,
        in state: inout State,
        _ body: (inout ShellWidgetDelivery) -> Void
    ) -> Bool {
        let key = InvocationKey(name: name, generation: generation)
        if state.invoking[key] != nil {
            body(&state.invoking[key]!)
            return false
        }
        if let pendingGeneration = state.pending[name]?.generation {
            guard pendingGeneration <= generation else { return false }
            if pendingGeneration < generation {
                state.pending[name] = ShellWidgetDelivery(generation: generation)
            }
        }
        body(&state.pending[name, default: ShellWidgetDelivery(generation: generation)])
        return Self.schedule(&state)
    }

    private static func schedule(_ state: inout State) -> Bool {
        guard !state.scheduled else { return false }
        state.scheduled = true
        return true
    }

    private func deliver() {
        DispatchQueue.main.async { [self] in
            let batch = state.withLock { state in
                let pending = state.pending
                state.pending = [:]
                state.scheduled = false
                return pending
            }
            if ShellFrameTrace.shared.isActive {
                for delivery in batch.values {
                    for tree in delivery.trees.values {
                        ShellFrameTrace.shared.record(.outboxDrain, context: tree.trace)
                    }
                }
            }
            drain(batch)
        }
    }
}
