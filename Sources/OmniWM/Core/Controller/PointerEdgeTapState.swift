// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct PointerEdgeTapState {
    enum Action { case wait, reenable, remove }

    private(set) var placement = CGEventTapPlacement.headInsertEventTap
    private var runLoop: CFRunLoop?
    private var running = false
    private var stopRequested = false
    var needsReenable = false

    var ownsCrossings: Bool {
        runLoop != nil && !stopRequested
    }

    mutating func setPlacement(_ next: CGEventTapPlacement) {
        guard placement != next else { return }
        placement = next
        interrupt()
    }

    mutating func requestStart() -> Bool {
        stopRequested = false
        guard !running else { return false }
        running = true
        return true
    }

    mutating func requestStop() {
        stopRequested = true
        interrupt()
    }

    mutating func didInstall(on loop: CFRunLoop) {
        runLoop = loop
    }

    mutating func nextAction(at installed: CGEventTapPlacement) -> Action {
        defer { needsReenable = false }
        guard !stopRequested, installed == placement else {
            runLoop = nil
            return .remove
        }
        return needsReenable ? .reenable : .wait
    }

    mutating func finishRemoval() -> Bool {
        if stopRequested { running = false }
        return running
    }

    mutating func installationFailed() {
        running = false
        needsReenable = false
    }

    private func interrupt() {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(runLoop)
    }
}
