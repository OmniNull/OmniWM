// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SurfaceReconciler {
    func noteSessionStateChanged(_ scope: SessionSurfaceInvalidationScope) {
        checkSelectedTabWhenFocused()
        if inactiveDimmer.isEngaged { inactiveDimmer.noteFocusChanged() }
        switch scope {
        case .full:
            noteWorldChanged()
        case .border,
             .layoutEdge:
            noteBorderChanged()
        case .bars:
            noteInvalidation(.bars)
        }
    }

    func noteInactiveDimmingInvalidation(_ domains: InvalidationDomain) {
        guard inactiveDimmer.isEngaged else { return }
        if domains == .focusCommit {
            inactiveDimmer.noteFocusChanged()
        } else if domains.isEmpty || !domains.isDisjoint(with: [.focus, .windowRole]) {
            inactiveDimmer.noteEligibilityChanged()
        }
    }

    func flushInactiveDimmingWrites() {
        guard inactiveDimmer.isEngaged else { return }
        inactiveDimmer.noteFocusChanged()
        noteBorderChanged()
    }

    func noteOverviewVisibilityChanged(isOpen: Bool) {
        guard inactiveDimmer.isEngaged else { return }
        if isOpen {
            inactiveDimmer.noteFocusChanged()
            reconcileInactiveDimming()
        } else {
            inactiveDimmer.reseedFocus()
            noteBorderChanged()
        }
    }

    func applyBorderSettings(_ borders: BorderSettings, bordersEnabled: Bool) {
        if !bordersEnabled {
            cleanupBorder()
        }
        inactiveDimmer.configure(InactiveDimmingConfiguration(borders))
    }

    func replayInactiveDimmingRecords() {
        guard let controller else { return }
        inactiveDimmer.replayRecords(journal: controller.settings.runtimeState)
    }

    func retryInactiveDimmingRestores() {
        guard inactiveDimmer.isEngaged, let controller else { return }
        inactiveDimmer.retryUnresolvedRestores(journal: controller.settings.runtimeState)
    }

    func restoreInactiveDimming() {
        guard inactiveDimmer.isEngaged, let controller else { return }
        inactiveDimmer.restoreAll(journal: controller.settings.runtimeState)
    }

    func reconcileInactiveDimming() {
        guard let controller, controller.hasStartedServices,
              !controller.layoutRefreshController.workspaceSwipe.hasPresentation
        else { return }
        let settings = controller.settings
        inactiveDimmer.reconcile(
            manager: controller.workspaceManager,
            settings: settings,
            suspended: controller.isOverviewOpen()
        )
        guard let revision = inactiveDimmer.beginAwaitingRecords() else { return }
        let journal = settings.runtimeState
        inactiveDimmer.recordsSave = Task { [weak self] in
            await journal.waitForPendingSave()
            guard let self else { return }
            if !journal.hasPersisted(through: revision) { inactiveDimmer.noteRecordsUnsaved() }
            flushInactiveDimmingWrites()
        }
    }
}
