// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SurfaceReconciler {
    enum ReconcileScope: Int, Comparable {
        case barsOnly = -1
        case borderOnly
        case bordersAndBars
        case fullScene

        func coalesced(with other: Self) -> Self {
            self != other && (self == .barsOnly || other == .barsOnly)
                ? .fullScene
                : max(self, other)
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }
}
