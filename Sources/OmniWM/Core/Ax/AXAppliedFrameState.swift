// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct AXAppliedFrameState {
    enum Target {
        case confirmedWrite(CGRect)
        case converged(CGRect)
        case repeatedReversion(CGRect)
    }

    let frame: CGRect
    let verifiedComponents: AXFrameComponents
    let target: Target?

    var convergedTargetFrame: CGRect? {
        switch target {
        case let .converged(frame),
             let .repeatedReversion(frame): frame
        case .confirmedWrite,
             nil: nil
        }
    }

    var didConvergeAfterWriteFailure: Bool {
        if case .converged = target { return true }
        return false
    }

    func clearingPostConfirmationReversion() -> Self {
        switch target {
        case .confirmedWrite,
             .repeatedReversion:
            Self(frame: frame, verifiedComponents: verifiedComponents, target: nil)
        case .converged,
             nil:
            self
        }
    }

    static func accepting(
        _ confirmedFrame: CGRect,
        writeResult: AXFrameWriteResult,
        priorState: Self?,
        target: Target?
    ) -> Self {
        let verifiedComponents: AXFrameComponents
        let appliedFrame: CGRect
        if writeResult.observedFrame != nil {
            verifiedComponents = .all
            appliedFrame = confirmedFrame
        } else {
            var retained = priorState?.verifiedComponents ?? []
            retained.subtract(writeResult.components)
            if writeResult.writeOrder == .positionWithMatchingSize {
                retained.insert(.size)
            }
            verifiedComponents = retained
            var composedFrame = confirmedFrame
            if !writeResult.components.contains(.position), let priorState {
                composedFrame.origin = priorState.frame.origin
            }
            if !writeResult.components.contains(.size), let priorState {
                composedFrame.size = priorState.frame.size
            }
            if let matchedSize = writeResult.matchedSize {
                composedFrame.origin.y = confirmedFrame.maxY - matchedSize.height
                composedFrame.size = matchedSize
            }
            appliedFrame = composedFrame
        }
        return Self(
            frame: appliedFrame,
            verifiedComponents: verifiedComponents,
            target: target
        )
    }

    var verifiedSize: CGSize? {
        verifiedComponents.contains(.size) ? frame.size : nil
    }

    func matches(target: CGRect, components: AXFrameComponents) -> Bool {
        if axFrameMatches(frame, target: target, components: components) { return true }
        guard components == .all else { return false }
        switch self.target {
        case let .converged(frame):
            return frame.approximatelyEqual(to: target, tolerance: FrameTolerance.frameWrite)
        case let .repeatedReversion(frame):
            return frame == target
        case .confirmedWrite,
             nil:
            return false
        }
    }

    func appendStateDescription(to parts: inout [String]) {
        parts.append("lastApplied=\(TraceFormat.rect(frame))")
        parts.append("verifiedComponents=\(verifiedComponents.rawValue)")
        if let target = convergedTargetFrame {
            parts.append("convergedTarget=\(TraceFormat.rect(target))")
        }
    }
}
