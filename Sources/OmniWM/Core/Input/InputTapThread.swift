// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import os
import Synchronization

private struct TouchCountProviderBox: Sendable {
    var provider: (@Sendable () -> Int)?
}

final class InputTapThread: @unchecked Sendable {
    private var thread: Thread?
    private var runLoopRef: CFRunLoop?
    private var sessionTapRef: CFMachPort?
    private var windowConnectionRef: SkyLight.WindowInfoConnection?
    private let condition = NSCondition()
    private var started = false

    private let filterLock = OSAllocatedUnfairLock(initialState: TapFilterSnapshot())
    private let touchCountLock = OSAllocatedUnfairLock(initialState: TouchCountProviderBox())
    let swallowedCoasting = Atomic<UInt64>(0)
    let picturedWindows: PicturedWindows

    init(picturedWindows: PicturedWindows = PicturedWindows()) {
        self.picturedWindows = picturedWindows
    }

    var touchCountProvider: (@Sendable () -> Int)? {
        get { touchCountLock.withLock { $0.provider } }
        set { touchCountLock.withLock { $0.provider = newValue } }
    }

    var runLoop: CFRunLoop? {
        condition.lock()
        defer { condition.unlock() }
        return runLoopRef
    }

    var sessionTap: CFMachPort? {
        get { condition.withLock { sessionTapRef } }
        set { condition.withLock { sessionTapRef = newValue } }
    }

    var windowConnection: SkyLight.WindowInfoConnection? {
        get { condition.withLock { windowConnectionRef } }
        set { condition.withLock { windowConnectionRef = newValue } }
    }

    var filterSnapshot: TapFilterSnapshot {
        filterLock.withLock { $0 }
    }

    func updateFilterSnapshot(_ mutate: @Sendable (inout TapFilterSnapshot) -> Void) {
        filterLock.withLock(mutate)
    }

    func startAndGetRunLoop() -> CFRunLoop {
        condition.lock()
        defer { condition.unlock() }
        if !started {
            started = true
            let tapThread = Thread { [weak self] in
                guard let self else { return }
                let currentRunLoop = CFRunLoopGetCurrent()
                self.condition.lock()
                self.runLoopRef = currentRunLoop
                self.condition.signal()
                self.condition.unlock()

                var context = CFRunLoopSourceContext()
                if let dummySource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context) {
                    CFRunLoopAddSource(currentRunLoop, dummySource, .commonModes)
                }

                while !Thread.current.isCancelled {
                    let result = CFRunLoopRunInMode(.defaultMode, 1.0e10, false)
                    if result == .stopped || result == .finished {
                        break
                    }
                }
            }
            tapThread.name = "app.omniwm.input-tap"
            tapThread.qualityOfService = .userInteractive
            self.thread = tapThread
            tapThread.start()

            while runLoopRef == nil {
                condition.wait()
            }
        }
        return runLoopRef!
    }

    func stop() {
        clearLeftMovePress()
        clearRightResizePress()
        condition.lock()
        guard started, let targetThread = thread else {
            condition.unlock()
            return
        }
        let loop = runLoopRef
        started = false
        runLoopRef = nil
        sessionTapRef = nil
        windowConnectionRef = nil
        thread = nil
        condition.unlock()

        targetThread.cancel()
        if let loop {
            CFRunLoopStop(loop)
        }
    }
}

extension InputTapThread {
    nonisolated func evaluateTap(type: CGEventType, event: CGEvent) -> CGEvent? {
        let snap = filterSnapshot
        if snap.isInputSuppressed {
            if snap.activeCapture?.isMove == true {
                if type == .leftMouseUp {
                    releaseLeftMovePress(at: ScreenCoordinateSpace.toAppKit(point: event.location))
                    return nil
                }
                if type == .leftMouseDragged { return nil }
            }
            if snap.ownsRightResizePress {
                if type == .rightMouseUp {
                    releaseRightResizePress(at: ScreenCoordinateSpace.toAppKit(point: event.location))
                    return nil
                }
                if type == .rightMouseDragged { return nil }
            }
            return event
        }

        let route = picturedWindows.route(type, of: event)
        guard route != .nowhere || type.isOtherMouseButton else { return nil }
        route.address(event)
        let passed = evaluate(event, type: type, snap: snap)
        return route == .nowhere ? nil : passed
    }

    private nonisolated func evaluate(_ event: CGEvent, type: CGEventType, snap: TapFilterSnapshot) -> CGEvent? {
        switch type {
        case .mouseMoved:
            let location = ScreenCoordinateSpace.toAppKit(point: event.location)
            let modifiersRawValue = event.flags.rawValue
            let windowId = MouseEventHandler.eventWindowIdUnderPointer(event)
            EventIntake.post(.mouseMoved(
                location: location,
                modifiersRawValue: modifiersRawValue,
                windowIdUnderPointer: windowId
            ))
            return event

        case .leftMouseDown,
             .leftMouseDragged,
             .leftMouseUp:
            return evaluateLeftMouse(type: type, event: event, snap: snap)

        case .rightMouseDown,
             .rightMouseDragged,
             .rightMouseUp:
            return evaluateRightMouse(type: type, event: event, snap: snap)

        case .otherMouseDown,
             .otherMouseDragged,
             .otherMouseUp:
            return evaluateOtherMouse(type: type, event: event, snap: snap)

        case .scrollWheel:
            return evaluateScrollWheel(event: event, snap: snap)

        default:
            return event
        }
    }

    private nonisolated func evaluateLeftMouse(
        type: CGEventType,
        event: CGEvent,
        snap: TapFilterSnapshot
    ) -> CGEvent? {
        let location = ScreenCoordinateSpace.toAppKit(point: event.location)
        switch type {
        case .leftMouseDown:
            return evaluateLeftMouseDown(event, location: location, snap: snap)
        case .leftMouseDragged:
            guard snap.activeCapture?.button == .left else {
                EventIntake.post(.mouseDragged(button: .left, location: location))
                return event
            }
            if snap.activeCapture?.isMove == true {
                EventIntake.post(.modifierMouseMove(location, released: false))
                return nil
            }
            return forwardCapturedDrag(event, type: type, location: location, buttonNumber: 0)
        case .leftMouseUp:
            guard snap.activeCapture?.button == .left else {
                EventIntake.post(.leftMouseUp(location: location))
                return event
            }
            if snap.activeCapture?.isMove == true {
                releaseLeftMovePress(at: location)
                return nil
            }
            let suppress = evaluateAuthoritativeTapOnMain(
                type: type, location: location, modifiers: event.flags, buttonNumber: 0, scrollPayload: nil
            )
            return suppress ? nil : event
        default:
            return event
        }
    }

    private nonisolated func evaluateRightMouse(
        type: CGEventType,
        event: CGEvent,
        snap: TapFilterSnapshot
    ) -> CGEvent? {
        let location = ScreenCoordinateSpace.toAppKit(point: event.location)
        let flags = event.flags
        switch type {
        case .rightMouseDown:
            if !snap.rightResizeModifier.isEmpty,
               MouseEventHandler.modifierFlagsMatch(flags, required: snap.rightResizeModifier),
               evaluateAuthoritativeTapOnMain(
                   type: type, location: location, modifiers: flags, buttonNumber: 1, scrollPayload: nil,
                   windowIdUnderPointer: MouseEventHandler.pressedWindowId(event)
               )
            {
                updateFilterSnapshot { $0.ownsRightResizePress = true }
                return nil
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    _ = MouseEventHandler._instance?.receiveTapMouseDown(
                        at: location,
                        modifiers: flags,
                        button: .right
                    )
                }
            }
            return event
        case .rightMouseDragged:
            if snap.ownsRightResizePress {
                EventIntake.post(.modifierMouseResizeDragged(location))
                return nil
            }
            EventIntake.post(.mouseDragged(button: .right, location: location))
            return event
        case .rightMouseUp:
            if snap.ownsRightResizePress {
                releaseRightResizePress(at: location)
                return nil
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    MouseEventHandler._instance?.receiveTapMouseUp(at: location, button: .right)
                }
            }
            return event
        default:
            return event
        }
    }

    nonisolated func clearLeftMovePress() {
        updateFilterSnapshot {
            if $0.activeCapture == .leftMove { $0.activeCapture = nil }
        }
    }

    private nonisolated func releaseLeftMovePress(at location: CGPoint) {
        clearLeftMovePress()
        EventIntake.post(.modifierMouseMove(location, released: true))
    }

    nonisolated func clearRightResizePress() {
        updateFilterSnapshot { $0.ownsRightResizePress = false }
    }

    private nonisolated func releaseRightResizePress(at location: CGPoint) {
        clearRightResizePress()
        EventIntake.post(.modifierMouseResizeReleased(location))
    }

    private nonisolated func evaluateOtherMouse(
        type: CGEventType,
        event: CGEvent,
        snap: TapFilterSnapshot
    ) -> CGEvent? {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard MouseButtonBinding.supportedButtons.contains(button),
              snap.claimedOtherButtonMask & (UInt32(1) << button) != 0
        else {
            return event
        }
        let location = ScreenCoordinateSpace.toAppKit(point: event.location)
        let suppress = evaluateAuthoritativeTapOnMain(
            type: type, location: location, modifiers: event.flags, buttonNumber: button, scrollPayload: nil
        )
        return suppress ? nil : event
    }

    private nonisolated func evaluateScrollWheel(
        event: CGEvent,
        snap: TapFilterSnapshot
    ) -> CGEvent? {
        let momentumPhase = UInt32(event.getIntegerValueField(.scrollWheelEventMomentumPhase))
        if momentumPhase != 0, snap.claimsCoasting {
            swallowCoasting(event)
            return nil
        }
        let phase = UInt32(event.getIntegerValueField(.scrollWheelEventScrollPhase))
        let isTrackpad = momentumPhase != 0 || phase != 0
        let location = ScreenCoordinateSpace.toAppKit(point: event.location)
        let flags = event.flags

        if !isTrackpad {
            let isModified = !snap.scrollModifier.isEmpty
                && MouseEventHandler.mouseWheelModifiersMatch(flags, required: snap.scrollModifier)
            guard isModified else {
                let payload = MouseEventHandler.scrollPayload(event, at: location, modifiersRawValue: flags.rawValue)
                EventIntake.post(.mouseScroll(payload.payload))
                return event
            }
            let payload = MouseEventHandler.scrollPayload(event, at: location, modifiersRawValue: flags.rawValue)
            let suppress = evaluateAuthoritativeTapOnMain(
                type: .scrollWheel, location: location, modifiers: flags, buttonNumber: 0, scrollPayload: payload
            )
            return suppress ? nil : event
        }

        let isGestureCandidate = snap.gestureActiveOrLatched
            || (touchCountProvider?() ?? 0) >= snap.minGestureFingers
        guard isGestureCandidate else {
            return event
        }
        let payload = MouseEventHandler.scrollPayload(event, at: location, modifiersRawValue: flags.rawValue)
        let suppress = evaluateAuthoritativeTapOnMain(
            type: .scrollWheel, location: location, modifiers: flags, buttonNumber: 0, scrollPayload: payload
        )
        return suppress ? nil : event
    }

    private nonisolated func evaluateAuthoritativeTapOnMain(
        type: CGEventType,
        location: CGPoint,
        modifiers: CGEventFlags,
        buttonNumber: Int64,
        scrollPayload: (payload: MouseScrollIntake, traceMetadata: TrackpadScrollTrace.ScrollMetadata?)?,
        clickCount: Int64 = 1,
        windowIdUnderPointer: Int? = nil
    ) -> Bool {
        evaluateOnMain {
            MouseEventHandler._instance?.dispatchAuthoritativeTap(
                type: type,
                location: location,
                modifiers: modifiers,
                buttonNumber: buttonNumber,
                scrollPayload: scrollPayload,
                clickCount: clickCount,
                windowIdUnderPointer: windowIdUnderPointer
            ) ?? false
        }
    }

    private nonisolated func evaluateOnMain(_ action: @MainActor @Sendable () -> Bool) -> Bool {
        if Thread.isMainThread { return MainActor.assumeIsolated(action) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(action) }
    }

    private nonisolated func captureModifierMove(
        at location: CGPoint, modifiers: CGEventFlags, windowId: Int?
    ) -> Bool {
        evaluateOnMain {
            guard let handler = MouseEventHandler._instance else { return false }
            if handler.isCapturingPerformance { handler.recordCGEvent(.leftMouseDown) }
            return handler.beginModifierMouseInteraction(
                .left, at: location, modifiers: modifiers, windowIdUnderPointer: windowId
            )
        }
    }
}

extension InputTapThread {
    nonisolated func evaluateLeftMouseDown(
        at location: CGPoint,
        modifiers: CGEventFlags,
        timestamp: CGEventTimestamp,
        clickCount: Int64 = 1,
        snapshot: TapFilterSnapshot,
        scriptGeometryWindowID: UInt32 = 0, picturedWindowId: Int? = nil,
        captureWindowFrames: () -> [WindowToken: CGRect]
    ) {
        let needsNativeResizeBaseline = snapshot.capturesNativeResizeBaseline
            && modifiers.isDisjoint(with: MouseEventHandler.relevantModifierFlags.subtracting(.maskAlternate))
        let windowServerFrames = needsNativeResizeBaseline ? captureWindowFrames() : [:]
        EventIntake.post(.leftMouseDown(.init(
            location: location,
            modifiers: modifiers,
            timestamp: timestamp,
            windowServerFrames: windowServerFrames,
            clickCount: clickCount,
            scriptGeometryGeneration: snapshot.scriptGeometryGeneration,
            scriptGeometryWindowID: scriptGeometryWindowID, picturedWindowId: picturedWindowId
        )))
    }

    private nonisolated func evaluateLeftMouseDown(
        _ event: CGEvent,
        location: CGPoint,
        snap: TapFilterSnapshot
    ) -> CGEvent? {
        let flags = event.flags
        let clickCount = event.getIntegerValueField(.mouseEventClickState)
        if let press = snap.leftPress {
            if !press.move.isEmpty, MouseEventHandler.modifierFlagsMatch(flags, required: press.move),
               captureModifierMove(
                   at: location, modifiers: flags, windowId: MouseEventHandler.pressedWindowId(event)
               )
            {
                updateFilterSnapshot {
                    $0.activeCapture = .leftMove
                    $0.fusionDoubleClickArmedAt = nil
                }
                return nil
            }
            if MouseEventHandler.asksAboutFusionDoubleClick(
                clickCount: clickCount, flags: flags, armedAt: press.armedAt, location: location
            ) {
                let suppress = evaluateAuthoritativeTapOnMain(
                    type: .leftMouseDown, location: location, modifiers: flags, buttonNumber: 0, scrollPayload: nil,
                    clickCount: clickCount
                )
                return suppress ? nil : event
            }
        }
        let scriptGeometryWindowID: UInt32 = if snap.scriptGeometryGeneration != 0,
                                                let id = MouseEventHandler.pressedWindowId(event)
        {
            UInt32(id)
        } else {
            0
        }
        evaluateLeftMouseDown(
            at: location,
            modifiers: flags,
            timestamp: event.timestamp,
            clickCount: clickCount,
            snapshot: snap,
            scriptGeometryWindowID: scriptGeometryWindowID,
            picturedWindowId: PicturedWindows.windowId(namedBy: event),
            captureWindowFrames: captureWindowFrames
        )
        return event
    }

    private nonisolated func forwardCapturedDrag(
        _ event: CGEvent,
        type: CGEventType,
        location: CGPoint,
        buttonNumber: Int64
    ) -> CGEvent? {
        let flags = event.flags
        guard !Thread.isMainThread else {
            let suppress = evaluateAuthoritativeTapOnMain(
                type: type, location: location, modifiers: flags, buttonNumber: buttonNumber, scrollPayload: nil
            )
            return suppress ? nil : event
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                _ = MouseEventHandler._instance?.dispatchAuthoritativeTap(
                    type: type, location: location, modifiers: flags, buttonNumber: buttonNumber, scrollPayload: nil
                )
            }
        }
        return nil
    }
}
