// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct OffsetTransition: Equatable {
    enum Kind: Equatable {
        case jump
        case spring(SpringConfig)
        case navigationSpring(SpringConfig)
        case deceleration
        case edgeScroll(speed: CGFloat)
    }

    var rebaseDelta: CGFloat = 0
    var kind: Kind?
}

struct NiriFullscreenViewportRestore: Equatable {
    let token: WindowToken
    let offset: CGFloat
    let geometry: NiriSizingGeometry
}

enum NiriExplicitAlignment: Equatable {
    case edge
    case center(stripStart: CGFloat, columnIndex: Int)
}

struct ViewportState: Equatable {
    var activeColumnIndex: Int = 0

    var viewOffset: CGFloat = 0.0

    var preservesGestureOffset = false

    var offsetTransition = OffsetTransition()

    var selectedNodeId: NodeId? {
        didSet {
            if fullscreenViewportRestore != nil || explicitAlignment != nil, selectedNodeId != oldValue {
                fullscreenViewportRestore = nil
                explicitAlignment = nil
            }
        }
    }

    var clickFocusedNodeId: NodeId?

    var explicitAlignment: NiriExplicitAlignment?

    var fullscreenViewportRestore: NiriFullscreenViewportRestore?

    var activatePrevColumnOnRemoval: CGFloat?

    var displayRefreshRate: Double = 60.0
}

extension ViewportState {
    var hasExplicitAlignment: Bool {
        explicitAlignment != nil
    }

    var hasPendingOffsetAnimation: Bool {
        switch offsetTransition.kind {
        case .spring,
             .navigationSpring,
             .deceleration,
             .edgeScroll: true
        default: false
        }
    }

    mutating func rebaseOffset(by delta: CGFloat) {
        viewOffset += delta
        offsetTransition.rebaseDelta += delta
    }

    mutating func jumpOffset(to offset: CGFloat) {
        offsetTransition.rebaseDelta += offset - viewOffset
        viewOffset = offset
        offsetTransition.kind = .jump
    }

    mutating func springOffset(to offset: CGFloat, config: SpringConfig? = nil) {
        viewOffset = offset
        offsetTransition.kind = .spring(config ?? .niriHorizontalViewMovement)
    }

    mutating func decelerateOffset(to offset: CGFloat) {
        viewOffset = offset
        offsetTransition.kind = .deceleration
    }

    mutating func edgeScrollOffset(to limit: CGFloat, speed: CGFloat) {
        viewOffset = limit
        offsetTransition.kind = .edgeScroll(speed: speed)
    }

    mutating func clearOffsetTransition() {
        offsetTransition = OffsetTransition()
    }
}
