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

    func flush() async {
        while let save = last {
            await save.value
            if save == last { last = nil }
        }
        await configuration.flush()
    }
}
