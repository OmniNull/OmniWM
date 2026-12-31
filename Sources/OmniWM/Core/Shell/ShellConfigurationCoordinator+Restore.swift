// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

final class ShellUndoStep: Sendable {
    @TaskLocal static var recording: ShellUndoStep?
    private let written = Mutex<[ShellLuauConfirmation]>([])

    var changes: [ShellLuauConfirmation] {
        written.withLock { $0 }
    }

    func record(_ change: ShellLuauConfirmation) {
        written.withLock { changes in
            if let joined = changes.last?.followed(by: change) { changes[changes.count - 1] = joined }
            else { changes.append(change) }
        }
    }
}

extension ShellConfigurationCoordinator {
    func restore(_ changes: [ShellLuauConfirmation]) async throws {
        _ = try await editFile(refreshMetadata: false) { directory in
            try ShellLuauConfirmation.restore(changes, in: directory)
        }
    }
}
