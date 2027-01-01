// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension OverviewController {
    func announce(_ mutation: StructuralMutation, place: String = "") {
        let title = title(of: mutation.selectedHandle)
        let moved = mutation.sourceWorkspaceId != mutation.destinationWorkspaceId || !place.isEmpty
        windowSession.show(OverviewNotice(
            text: moved ? "\(title) is now in \(name(of: mutation.destinationWorkspaceId))\(place)." :
                "\(title) moved.",
            buttons: [.undo]
        ))
    }

    func stepBack(redo: Bool) {
        guard let mutation = stepPlacementHistory(redo: redo) else {
            windowSession
                .show(OverviewNotice(text: redo ? "There’s nothing to redo." : "There’s nothing to take back."))
            return
        }
        guard !redo else {
            announce(mutation)
            return
        }
        let title = title(of: mutation.selectedHandle)
        windowSession.show(OverviewNotice(text: "\(title) is back in \(name(of: mutation.destinationWorkspaceId))."))
    }

    func offerPictures() {
        guard case .open = state, let wmController, let notice = environment.picturesNotice(wmController)
        else { return }
        windowSession.show(notice)
    }

    func press(_ button: OverviewNotice.Button) {
        switch button {
        case .undo: stepBack(redo: false)
        case .pictures:
            guard case .open = state else { return }
            dismiss(animated: false)
            if let wmController { environment.askForPictures(wmController) }
        case .restart:
            dismiss(animated: false)
            FeatureAccess.restart()
        case .notNow:
            wmController?.settings.runtimeState.previewsOfferDeclined = true
            windowSession.hideNotice()
        }
    }

    private func title(of handle: WindowHandle) -> String {
        projection.layoutsByMonitor.values.lazy.compactMap { $0.window(for: handle)?.title }.first ?? "The window"
    }

    private func name(of workspaceId: WorkspaceDescriptor.ID) -> String {
        projection.layoutsByMonitor.values.lazy
            .compactMap { $0.workspaceSections.first { $0.workspaceId == workspaceId }?.title }.first
            ?? wmController?.workspaceManager.descriptor(for: workspaceId)?.name ?? "a new workspace"
    }
}
