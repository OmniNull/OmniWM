// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Dispatch

enum IntakeEvent: Sendable {
    case axWindow(AXWindowIntakeEvent)
    case application(ApplicationIntakeEvent)
    case observedApplication(ApplicationIntakeEvent, ScriptApplicationIntake)
    case activationFactsResolved(ActivationFacts)
    case focusedAdmissionRetryFactRequestSuperseded(AdmissionRetryExecution)
    case activeSpaceChanged
    case cgs(CGSWindowEvent)
    case display(DisplayConfigurationObserver.DisplayEvent)
    case externalClaimsChanged(revision: UInt64)
    case hotkeyInvocation(HotkeyInvocation)
    case windowSwitcherAction(WindowSwitcherAction, generation: UInt64)
    case intentExpired(intentId: IntentID, deadlineGeneration: UInt64)
    case ipcCommand(IPCCommandIntake)
    case leftMouseDown(LeftMouseDownIntake)
    case leftMouseUp(location: CGPoint, receivedDragWithoutWindow: Bool = false)
    case mouseDragged(button: MouseEventHandler.MouseButton, location: CGPoint)
    case modifierMouseMove(CGPoint, released: Bool)
    case modifierMouseResizeDragged(CGPoint)
    case modifierMouseResizeReleased(CGPoint)
    case mouseMoved(location: CGPoint, modifiersRawValue: UInt64, windowIdUnderPointer: Int?)
    case mouseScroll(MouseScrollIntake)
    case nativeFullscreenTransitionExpired(originalToken: WindowToken, generation: Int)
    case pointerEdgeCrossed(target: Monitor.ID)
    case pointerEdgeOwnershipChanged
    case secureInputStateMayHaveChanged(session: UInt32)
    case systemSleep
    case systemWake
    case windowConstraintsResolved(WindowConstraintsFact)
}

struct StampedIntakeEvent: Sendable {
    let seq: UInt64
    let event: IntakeEvent
    let enqueuedUptimeNs: UInt64?

    init(
        seq: UInt64,
        event: IntakeEvent,
        enqueuedUptimeNs: UInt64? = EventIntakeTrace.shared.isActive ? DispatchTime.now().uptimeNanoseconds : nil
    ) {
        self.seq = seq
        self.event = event
        self.enqueuedUptimeNs = enqueuedUptimeNs
    }

    func replacingEvent(with event: IntakeEvent) -> StampedIntakeEvent {
        StampedIntakeEvent(seq: seq, event: event, enqueuedUptimeNs: enqueuedUptimeNs)
    }
}
