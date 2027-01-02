// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension AppDelegate {
    func allowQuittingWithOpenSheets() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(sheetBegins), name: NSWindow.willBeginSheetNotification, object: nil
        )
    }

    @objc private func sheetBegins(_ notification: Notification) {
        let parent = notification.object as? NSWindow
        Task { @MainActor in
            for sheet in parent?.sheets ?? [] { sheet.preventsApplicationTerminationWhenModal = false }
        }
    }

    func prepareShellForQuit(
        controller: WMController,
        confirmDiscard: (Error) -> Bool
    ) async -> Bool {
        do {
            try await controller.clipboardHistoryService.flushForQuit()
        } catch {
            guard confirmDiscard(error) else {
                controller.clipboardHistoryService.resumeAfterCanceledQuit()
                return false
            }
        }
        controller.shellAppWindowManager.shutdown()
        await controller.workspaceBarManager.flushShellForQuit()
        return true
    }
}
