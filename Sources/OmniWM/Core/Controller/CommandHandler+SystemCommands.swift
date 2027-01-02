// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

@MainActor
struct SystemCommandActions {
    var confirmEmptyTrash: () -> Bool = { SystemCommandPrompt.confirmEmptyTrash() }
    var emptyTrash: @Sendable () -> String? = { TrashEmptying.empty() }
    var reportTrashProblem: (String) -> Void = { SystemCommandPrompt.reportTrashProblem($0) }
    var runSession: (ShellSessionCommand) -> Bool = { ShellSession.perform($0) }
    fileprivate var isEmptyingTrash = false
}

extension CommandHandler {
    func performSystemCommand(_ command: IPCSystemCommand) -> ExternalCommandResult {
        let session: ShellSessionCommand
        switch command {
        case .emptyTrash:
            guard !system.isEmptyingTrash else { return .noChange }
            system.isEmptyingTrash = true
            return .pending(Task {
                defer { system.isEmptyingTrash = false }
                return await askToEmptyTrash()
            })
        case .lockScreen: session = .lock
        case .sleep: session = .sleep
        case .logOut: session = .logout
        case .restart: session = .restart
        case .shutDown: session = .shutdown
        }
        return system.runSession(session) ? .executed : .windowActionFailed
    }

    private func askToEmptyTrash() async -> ExternalCommandResult {
        let (confirm, report) = (system.confirmEmptyTrash, system.reportTrashProblem)
        let isConfirmed = await withCheckedContinuation { answer in
            scheduleOnMainRunLoop { answer.resume(returning: confirm()) }
        }
        guard isConfirmed else { return .noChange }
        let problem = await Task.detached(priority: .utility, operation: system.emptyTrash).value
        guard let problem else { return .executed }
        scheduleOnMainRunLoop { report(problem) }
        return .windowActionFailed
    }
}
