// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class ShellSaves {
    typealias Step = ShellUndoStep

    private let configuration: ShellConfigurationCoordinator
    private var last: Task<Void, Never>?

    init(_ configuration: ShellConfigurationCoordinator) {
        self.configuration = configuration
    }

    @discardableResult
    func run(_ save: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = last
        let next = Task {
            await previous?.value
            await save()
        }
        last = next
        return next
    }

    func runCancellable(_ save: @escaping @MainActor () async -> Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        var succeeded = false
        let pending = run {
            guard !Task.isCancelled else { return }
            succeeded = await save()
        }
        return await withTaskCancellationHandler {
            await pending.value
            return succeeded
        } onCancel: {
            pending.cancel()
        }
    }

    func write(_ step: Step, _ change: @MainActor () async throws -> Void) async throws {
        try await Step.$recording.withValue(step) { try await change() }
    }

    func takeBack(_ step: Step) async throws {
        guard !step.changes.isEmpty else { return }
        try await configuration.restore(step.changes)
    }

    func select(_ style: String, step: Step, restoring: Bool) async throws {
        if restoring { try await takeBack(step) }
        else { try await write(step) { _ = try await configuration.selectProfile(style) } }
    }

    func applyBar(_ profile: String, adding widgets: [String], step: Step) async throws {
        do {
            try await write(step) {
                try Task.checkCancellation()
                let previous = configuration.config.profile
                if !widgets.isEmpty { try await add(widgets, to: profile) }
                try Task.checkCancellation()
                guard configuration.config.profile == previous else {
                    throw ShellStyleInstaller.Failure("The active style changed. Review your bar again.")
                }
                if previous != profile { try await configuration.selectProfile(profile) }
                try Task.checkCancellation()
                guard configuration.config.profile == profile,
                      widgets.allSatisfy({ configuration.config.barLane(of: $0) != nil })
                else {
                    throw ShellStyleInstaller.Failure("The bar changed. Review your choices and try again.")
                }
            }
        } catch {
            try await takeBack(step)
            throw error
        }
    }

    private func add(_ widgets: [String], to profile: String) async throws {
        var unavailable: String?
        try await configuration.editBar(profile: profile) { layout in
            var additions: [String] = []
            for widget in widgets where layout.lane(of: widget) == nil && !additions.contains(widget) {
                guard layout.source(of: widget) != nil else {
                    unavailable = widget
                    return
                }
                additions.append(widget)
            }
            layout.trailing.insert(contentsOf: additions, at: 0)
        }
        if let unavailable {
            throw ShellStyleInstaller.Failure("\(unavailable) isn't available on this bar.")
        }
    }

    func flush() async {
        while let save = last {
            await save.value
            if save == last { last = nil }
        }
        await configuration.flush()
    }
}
