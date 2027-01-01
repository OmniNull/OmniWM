// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

struct ShellWidgetDelivery: Sendable {
    struct Acknowledgement: Equatable, Sendable {
        let invocationID: UInt64
        let failed: Bool
        let changed: Bool
    }

    struct Tree: Sendable {
        var nodes: [UInt8] = []
        var sequence = 0
        var trace: ShellFrameTraceContext?

        var demand: UInt64 {
            nodes.withUnsafeBytes { bytes in
                let header = bytes.loadUnaligned(as: omni_wire_header.self)
                return header.deps | (header.flags & OMNI_WIRE_AUDIO != 0 ? ShellDataKey.spectrum.bit : 0)
            }
        }
    }

    struct FailedTree: Equatable, Sendable {
        var failure: ShellScriptFailure
        var deps: UInt64 = 0
    }

    struct Failures: Sendable {
        var script: ShellScriptFailure?
        var trees: [ShellTreeKey: FailedTree] = [:]
    }

    let generation: Int
    var epoch = 0
    var trees: [ShellTreeKey: Tree] = [:]
    var acknowledgements: [ShellTreeKey: Acknowledgement] = [:]
    var strings: [UInt8] = []
    var stringCount = 0
    var shaped: ShellShapedTexts?
    private(set) var failures: Failures?
    var backgroundDemand: UInt64?
    var reload = false
    var drewNewOptions = false
    var failure: ShellScriptFailure? {
        guard let failures else { return nil }
        return failures.script ?? failures.trees.values.first?.failure
    }

    var failedTrees: [ShellTreeKey: FailedTree] {
        get { failures?.trees ?? [:] }
        set { setFailures(script: failures?.script, trees: newValue) }
    }

    var requests: [ShellWidgetScriptRequest] {
        effects?.commands ?? []
    }

    var flexCommands: [ShellWidgetFlexCommand] {
        requests.compactMap { $0.kind == .flexCommand ? ShellWidgetFlexCommand(name: $0.text) : nil }
    }

    struct ServiceEffects: Sendable {
        var desktop: [ShellDesktopSubmission] = []
        var network: [ShellNetworkApproval] = []
        var providers: [ShellProviderApproval] = []

        var isEmpty: Bool {
            desktop.isEmpty && network.isEmpty && providers.isEmpty
        }

        mutating func append(_ next: borrowing ServiceEffects) {
            desktop.append(contentsOf: next.desktop)
            network.append(contentsOf: next.network)
            providers.append(contentsOf: next.providers)
        }
    }

    struct Effects: Sendable {
        var commands: [ShellWidgetScriptRequest] = []
        var services: ServiceEffects?

        mutating func append(_ next: borrowing Effects) {
            commands.append(contentsOf: next.commands)
            if let services = next.services {
                if self.services == nil { self.services = services }
                else { self.services?.append(services) }
            }
        }
    }

    var configurationRequests: [ShellConfigurationRequest] = []
    var windowRequests: [ShellWindowRequest] = []
    var effects: Effects?
    var serviceEffects: ServiceEffects? {
        effects?.services
    }

    mutating func add(_ next: ShellShapedTexts?) {
        guard let next else { return }
        if shaped == nil { shaped = next }
        else { shaped!.merge(next) }
    }

    mutating func updateEffects(_ update: (inout Effects) -> Void) {
        if effects == nil { effects = Effects() }
        update(&effects!)
    }

    mutating func updateServiceEffects(_ update: (inout ServiceEffects) -> Void) {
        updateEffects { effects in
            if effects.services == nil { effects.services = ServiceEffects() }
            update(&effects.services!)
        }
    }

    mutating func cancelDesktop(_ id: ShellServiceID) {
        effects?.services?.desktop.removeAll { $0.request.id == id }
        if effects?.services?.isEmpty == true {
            effects?.services = nil
            if effects?.commands.isEmpty == true { effects = nil }
        }
    }

    init(generation: Int) {
        self.generation = generation
    }

    mutating func fail(_ failure: ShellScriptFailure, tree: ShellTreeKey?, deps: UInt64) {
        if let tree { failedTrees[tree] = .init(failure: failure, deps: deps) }
        else { setFailures(script: failures?.script ?? failure, trees: failedTrees) }
    }

    mutating func takeFailures(of next: Self) {
        guard failures != nil || next.failures != nil else { return }
        setFailures(
            script: failures?.script ?? next.failures?.script, trees: Self.failedTrees(failedTrees, after: next)
        )
    }

    private mutating func setFailures(script: ShellScriptFailure?, trees: [ShellTreeKey: FailedTree]) {
        failures = script == nil && trees.isEmpty ? nil : Failures(script: script, trees: trees)
    }

    static func failedTrees(_ known: [ShellTreeKey: FailedTree], after next: Self) -> [ShellTreeKey: FailedTree] {
        known.filter { next.trees[$0.key] == nil }.merging(next.failedTrees) { $1 }
    }
}
