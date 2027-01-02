// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ExternalCommandResult: Equatable, Sendable, Error {
    case executed
    case pending(Task<ExternalCommandResult, Never>)
    case ignoredDisabled
    case ignoredOverview
    case ignoredLayoutMismatch
    case staleWindowId
    case workspaceAssignmentConflict
    case workspaceStateConflict
    case notFound
    case noChange
    case attachedWindow
    case windowExternallyClaimed
    case windowActionFailed
    case invalidArguments
}

extension ExternalCommandResult {
    nonisolated(nonsending) func finished() async -> ExternalCommandResult {
        guard case let .pending(task) = self else { return self }
        return await task.value
    }
}

extension IPCCommandIntake {
    @MainActor
    func run(on controller: WMController) {
        let result = perform(controller)
        guard case let .pending(task) = result else { return completion(result) }
        Task { await completion(task.value) }
    }
}
