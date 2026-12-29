// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import OmniWMAutomation

extension CommandHandler {
    func performSystemCommand(_ command: IPCSystemCommand) -> ExternalCommandResult {
        switch command {
        case .emptyTrash:
            guard !isEmptyingTrash else { return .noChange }
            // The modal confirmation runs a nested event loop.
            isEmptyingTrash = true
            guard confirmEmptyTrash() else {
                isEmptyingTrash = false
                return .noChange
            }
            return .pending(Task { [emptyTrash] in
                defer { self.isEmptyingTrash = false }
                let failure: String? = await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .utility).async {
                        continuation.resume(returning: emptyTrash())
                    }
                }
                guard let failure else { return .executed }
                if let report = self.reportSystemCommandFailure {
                    report(failure)
                } else if let controller = self.controller {
                    self.scriptNotice.showTransient(failure, at: controller.currentMouseLocation())
                }
                return .windowActionFailed
            })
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
