// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
import OmniWMIPC

extension IPCCommandRouter {
    func handle(_ request: IPCWorkspaceRequest) -> ExternalCommandResult {
        if let guardResult = controller.automationRefusal {
            return guardResult
        }

        let action: WorkspaceTargetAction
        switch request {
        case .focusName:
            action = .focus
        case let .moveToMonitor(_, ipcDirection, force):
            action = .moveToMonitor(Direction(ipc: ipcDirection), force: force)
        case let .moveWindows(source, destination):
            return moveWorkspaceWindows(from: source, to: destination)
        case let .rename(_, displayName):
            action = .rename(displayName)
        }
        guard action.hasValidArguments else { return .invalidArguments }

        switch controller.resolveWorkspace(request.target) {
        case let .success(rawWorkspaceID):
            return controller.performWorkspaceTargetAction(action, onWorkspaceNamed: rawWorkspaceID)
        case let .failure(result):
            return result
        }
    }

    private func moveWorkspaceWindows(
        from source: WorkspaceTarget,
        to destination: WorkspaceTarget
    ) -> ExternalCommandResult {
        func resolve(_ target: WorkspaceTarget) throws(ExternalCommandResult) -> WorkspaceDescriptor.ID {
            let name = try controller.resolveWorkspace(target).get()
            guard let id = controller.workspaceManager.workspaceId(for: name, createIfMissing: false)
            else { throw .notFound }
            return id
        }
        do {
            return try controller.workspaceNavigationHandler.moveAllWindows(
                from: resolve(source),
                to: resolve(destination)
            )
        } catch {
            return error
        }
    }
}
