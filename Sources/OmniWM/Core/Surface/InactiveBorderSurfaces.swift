// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@MainActor
final class InactiveBorderSurfaces {
    typealias MakeApplier = @MainActor (_ surfaceID: String) -> BorderSurfaceApplier

    private var appliers: [WindowToken: BorderSurfaceApplier] = [:]
    private(set) var applied: [WindowToken: DesiredBorderSurface] = [:]
    private let makeApplier: MakeApplier
    var onNeedsReconcile: (@MainActor () -> Void)?

    init(makeApplier: @escaping MakeApplier) {
        self.makeApplier = makeApplier
    }

    func apply(
        _ desired: [DesiredBorderSurface],
        retaining focusedToken: WindowToken?,
        forceOrdering: Bool,
        refreshCornerRadii: (DesiredBorderSurface) -> Bool
    ) -> Bool {
        let wanted = Set(desired.map(\.token))
        for token in Array(appliers.keys) where !wanted.contains(token) {
            if token == focusedToken {
                hide(token)
            } else {
                remove(token)
            }
        }
        var needsRetry = false
        for surface in desired {
            let outcome = applier(for: surface.token).apply(
                surface,
                forceOrdering: forceOrdering,
                refreshCornerRadii: refreshCornerRadii(surface)
            )
            applied[surface.token] = outcome.didApply ? surface : nil
            needsRetry = needsRetry || outcome.needsWindowLevelRetry
        }
        return needsRetry
    }

    func hide(_ token: WindowToken) {
        appliers[token]?.apply(nil, forceOrdering: false)
        applied[token] = nil
    }

    func removeAll() {
        for token in Array(appliers.keys) {
            remove(token)
        }
    }

    private func remove(_ token: WindowToken) {
        appliers.removeValue(forKey: token)?.cleanup()
        applied[token] = nil
    }

    private func applier(for token: WindowToken) -> BorderSurfaceApplier {
        if let applier = appliers[token] { return applier }
        let applier = makeApplier("border-surface-\(token.pid)-\(token.windowId)")
        applier.onWindowLevelResolved = { [weak self] in self?.onNeedsReconcile?() }
        applier.onDisplayScaleInvalidated = { [weak self] in self?.onNeedsReconcile?() }
        applier.onCornerSampleResolved = { [weak self] in self?.onNeedsReconcile?() }
        appliers[token] = applier
        return applier
    }
}
