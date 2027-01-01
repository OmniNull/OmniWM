// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum OverviewPinch: Equatable {
    case began(CGPoint, magnification: CGFloat)
    case changed(magnification: CGFloat)
    case ended(CGPoint, magnification: CGFloat)
    case cancelled

    init?(_ event: NSEvent, pointer: () -> CGPoint?) {
        switch event.phase {
        case .began:
            guard let point = pointer() else { return nil }
            self = .began(point, magnification: event.magnification)
        case .changed:
            self = .changed(magnification: event.magnification)
        case .ended:
            guard let point = pointer() else { return nil }
            self = .ended(point, magnification: event.magnification)
        case .cancelled:
            self = .cancelled
        default:
            return nil
        }
    }

    func mapPoint(_ transform: (CGPoint) -> CGPoint) -> OverviewPinch {
        switch self {
        case let .began(point, magnification): .began(transform(point), magnification: magnification)
        case let .ended(point, magnification): .ended(transform(point), magnification: magnification)
        case .changed,
             .cancelled: self
        }
    }
}
