// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreFoundation
import Foundation
import QuartzCore

// A render that resizes a bar widget moves its slot on the main thread while
// its layers commit on the engine queue. Committed apart, one can reach the
// screen a frame before the other. Held renders commit after the main thread's
// commit, in one transaction with the glide that hides the move.
@MainActor
enum ShellHostCommit {
    typealias Work = @Sendable (CFTimeInterval) -> Void
    enum Hold: Sendable {
        case none
        case commit
        case move
    }

    private static var work: [Work] = []
    private static var holding: Set<ObjectIdentifier> = []
    private static var observer: CFRunLoopObserver?
    private static var awaiting: Set<ObjectIdentifier> = []
    private static var expired = false
    private static var reopened = false
    private static var waited = false
    private(set) static var generation = 0
    static let hostWait: CFTimeInterval = 0.05
    static var run: (@escaping @Sendable () -> Void) -> Void = { ShellLayerScene.engineQueue.async(execute: $0) }
    static func holds(_ scene: ShellLayerScene) -> Bool {
        holding.contains(ObjectIdentifier(scene))
    }

    nonisolated static func route(
        _ scene: ShellLayerScene,
        hold: Hold,
        _ work: @escaping @Sendable (CFTimeInterval?) -> Void
    ) {
        if Thread.isMainThread, MainActor.assumeIsolated({ hold != .none || holds(scene) }) {
            MainActor.assumeIsolated { after(scene, awaitingHost: hold == .move) { work($0) } }
        } else {
            ShellLayerScene.engineQueue.async { work(nil) }
        }
    }

    static func after(_ scene: ShellLayerScene? = nil, awaitingHost: Bool = false, _ item: @escaping Work) {
        work.append(item)
        if let scene {
            holding.insert(ObjectIdentifier(scene))
            if awaitingHost {
                if expired || (awaiting.isEmpty && waited) {
                    if !reopened {
                        reopened = true
                        expired = false
                        generation &+= 1
                    }
                } else if awaiting.isEmpty {
                    generation &+= 1
                }
                waited = true
                awaiting.insert(ObjectIdentifier(scene))
                let held = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + hostWait) {
                    if generation == held { expire() }
                }
            }
        }
        guard observer == nil else { return }
        // Core Animation commits the main thread's transaction before waiting,
        // at order 2,000,000; this runs right after it. Not on exit: a nested
        // run loop exits in the middle of a layout pass.
        let observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001
        ) { _, _ in
            MainActor.assumeIsolated {
                if releases { flush() }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    static func awaitsHost(_ scene: ShellLayerScene) -> Bool {
        awaiting.contains(ObjectIdentifier(scene))
    }

    static func placed(_ scene: ShellLayerScene) {
        awaiting.remove(ObjectIdentifier(scene))
    }

    static func expire() {
        expired = true
    }

    static var releases: Bool {
        awaiting.isEmpty || expired
    }

    static func flush() {
        if let observer { CFRunLoopObserverInvalidate(observer) }
        observer = nil
        generation &+= 1
        awaiting = []
        expired = false
        reopened = false
        waited = false
        let items = work
        work = []
        holding = []
        guard !items.isEmpty else { return }
        run {
            let time = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for item in items {
                item(time)
            }
            CATransaction.commit()
            CATransaction.flush()
        }
    }
}
