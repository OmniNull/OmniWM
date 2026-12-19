// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import os

@MainActor
final class ShellSurfaceGlide {
    private var placement: (origin: CGPoint, window: CGSize)?
    private let drift = OSAllocatedUnfairLock(initialState: CGPoint.zero)
    private nonisolated static let keys = (
        x: "sublayerTransform.translation.x",
        y: "sublayerTransform.translation.y"
    )

    func reset() {
        placement = nil
    }

    // A host layout that moves the view in its window would make the content
    // jump while its layers still animate. When the root animates, the content
    // is held where it was through the host's commit, then glides into place
    // with the root's animation.
    func place(_ view: ShellSurfaceView) {
        guard let window = view.window else { return }
        let size = window.frame.size
        let frame = view.convert(view.bounds, to: nil)
        let origin = CGPoint(x: frame.minX, y: size.height - frame.maxY)
        let last = placement
        placement = (origin, size)
        guard let last, last.window == size, let animation = view.surface?.glide, let layer = view.layer else { return }
        let offset = CGPoint(x: last.origin.x - origin.x, y: last.origin.y - origin.y)
        guard abs(offset.x) >= 0.5 || abs(offset.y) >= 0.5 else { return }
        if let scene = view.surface?.scene { ShellHostCommit.placed(scene) }
        nonisolated(unsafe) let host = layer
        // The engine queue takes the offset under the same lock, so a move
        // never lands between its read and its reset.
        let starts = drift.withLock { drift in
            let starts = drift == .zero
            drift.x += offset.x
            drift.y += offset.y
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            host.setValue(drift.x, forKeyPath: Self.keys.x)
            host.setValue(drift.y, forKeyPath: Self.keys.y)
            CATransaction.commit()
            return starts
        }
        guard starts else { return }
        let drift = drift
        ShellHostCommit.after { time in
            drift.withLock { drift in
                for (key, value) in [(Self.keys.x, drift.x), (Self.keys.y, drift.y)] {
                    host.setValue(0, forKeyPath: key)
                    guard abs(value) >= 0.5 else { continue }
                    let glide = animation.make(key)
                    glide.fromValue = value
                    glide.toValue = 0
                    glide.isAdditive = true
                    glide.beginTime = host.convertTime(time, from: nil)
                    host.add(glide, forKey: "omni.glide.\(key).\(time)")
                }
                drift = .zero
            }
        }
    }
}
