// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension ShellWidgetHost {
    func trackFailedTrees(_ delivery: ShellWidgetDelivery, of state: WidgetState) {
        guard state.hasFailedTrees || delivery.failures != nil else { return }
        state.failedTrees = ShellWidgetDelivery.failedTrees(state.failedTrees, after: delivery)
    }

    func settleFailure(of state: WidgetState) -> Bool {
        guard state.hasFailedTrees, let remaining = state.failedTrees.values.first else { return clearFailure(state) }
        if !state.failedTrees.values.contains(where: { $0.failure == state.lastFailure }) {
            report(state, remaining.failure)
        }
        return false
    }

    func settleFailedSurfaces(of state: WidgetState) {
        guard state.hasFailedTrees else { return }
        for key in state.failedTrees.keys {
            let surface = interactionSurface(key: key, for: state)
            if let popout, popout.surface === surface,
               popout.surface.scene.held != nil || state.renderedGeneration != state.generation
            {
                closePopout()
            } else {
                surface?.scene.releaseCommits()
            }
        }
    }
}

extension ShellWidgetHost.WidgetState {
    func noteFailedTrees() {
        hasFailedTrees = !failedTrees.isEmpty
        failedDeps = failedTrees.values.reduce(0) { $0 | $1.deps }
    }

    func forgetFailedTrees(where isForgotten: (ShellTreeKey) -> Bool) {
        guard hasFailedTrees else { return }
        failedTrees = failedTrees.filter { !isForgotten($0.key) }
    }
}
