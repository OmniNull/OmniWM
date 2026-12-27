// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation

extension CommandHandler {
    func performSystemCommand(_ command: IPCSystemCommand) -> ExternalCommandResult {
        switch command {
        case .emptyTrash:
            guard confirmEmptyTrash() else { return .noChange }
            guard let failure = emptyTrash() else { return .executed }
            if let reportSystemCommandFailure {
                reportSystemCommandFailure(failure)
            } else if let controller {
                scriptNotice.showTransient(failure, at: controller.currentMouseLocation())
            }
            return .windowActionFailed
        case .lockScreen:
            runSessionCommand(.lock)
        case .sleep:
            runSessionCommand(.sleep)
        case .logOut:
            runSessionCommand(.logout)
        case .restart:
            runSessionCommand(.restart)
        case .shutDown:
            runSessionCommand(.shutdown)
        }
        return .executed
    }
}
