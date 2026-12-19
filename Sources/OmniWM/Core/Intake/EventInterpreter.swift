// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class EventInterpreter: EventIntakeSink {
    weak var controller: WMController?
    private let callbackGenerationProvider: @MainActor (pid_t) -> UInt64?

    init(
        controller: WMController,
        callbackGenerationProvider: @escaping @MainActor (pid_t) -> UInt64? = {
            AppAXContextRegistry.contexts[$0]?.callbackGeneration
        }
    ) {
        self.controller = controller
        self.callbackGenerationProvider = callbackGenerationProvider
    }

    func handleIntakeEvent(_ stamped: StampedIntakeEvent) {
        guard let controller else { return }

        switch stamped.event {
        case let .activationFactsResolved(facts):
            controller.axEventHandler.handleActivationFactsResolved(facts)

        case let .focusedAdmissionRetryFactRequestSuperseded(execution):
            controller.axEventHandler.finishFocusedAdmissionRetryExecution(execution)

        case let .externalClaimsChanged(revision):
            controller.externalClaimCoordinator.handleClaimsChanged(revision: revision)

        case .activeSpaceChanged,
             .display,
             .nativeFullscreenTransitionExpired,
             .secureInputStateMayHaveChanged,
             .systemSleep,
             .systemWake:
            handleLifecycleIntakeEvent(stamped.event, controller: controller)

        case let .application(event):
            handleApplicationIntakeEvent(event, sequence: stamped.seq, controller: controller)

        case let .observedApplication(event, identity):
            handleApplicationIntakeEvent(event, sequence: stamped.seq, controller: controller)
            ConfigScriptEventObservers.applicationChanged(event, identity: identity, controller: controller)

        case let .axWindow(event):
            handleAXWindowIntakeEvent(event, sequence: stamped.seq, controller: controller)

        case let .cgs(event):
            controller.axEventHandler.handleCGSEvent(event, sequence: stamped.seq)

        case let .hotkeyInvocation(invocation):
            handleHotkeyInvocation(invocation, sequence: stamped.seq, controller: controller)

        case let .windowSwitcherAction(action, generation):
            controller.handleWindowSwitcherAction(action, generation: generation)

        case let .intentExpired(intentId, deadlineGeneration):
            controller.axEventHandler.handleIntentExpired(
                intentId,
                deadlineGeneration: deadlineGeneration
            )

        case let .ipcCommand(intake):
            controller.noteUserAction()
            intake.completion(intake.perform(controller))

        case .leftMouseDown,
             .leftMouseUp,
             .mouseDragged,
             .modifierMouseMove,
             .modifierMouseResizeDragged,
             .modifierMouseResizeReleased,
             .mouseMoved,
             .mouseScroll:
            handleMouseIntakeEvent(stamped.event, handler: controller.mouseEventHandler)

        case let .pointerEdgeCrossed(target):
            controller.mouseWarpHandler.notePointerEdgeCrossing(to: target)

        case .pointerEdgeOwnershipChanged:
            controller.mouseEventHandler.reconcileMouseMoveSubscription()

        case let .windowConstraintsResolved(fact):
            controller.layoutRefreshController.applyResolvedConstraints(fact)
        }
    }

    private func handleMouseIntakeEvent(_ event: IntakeEvent, handler: MouseEventHandler) {
        switch event {
        case let .leftMouseDown(press):
            handler.receiveTapMouseDown(
                at: press.location,
                modifiers: press.modifiers,
                clickCount: press.clickCount,
                queuedLeftPress: press
            )

        case let .leftMouseUp(location, receivedDragWithoutWindow):
            handler.receiveTapMouseUp(at: location, drainPendingEvents: false)
            if receivedDragWithoutWindow {
                handler.dispatchAnnotatedLeftMouseDragged(at: location, windowIdUnderPointer: nil)
            }

        case let .mouseDragged(button, location):
            handler.dispatchQueuedMouseDragged(at: location, button: button)

        case let .modifierMouseMove(location, released):
            handler.handleModifierMouseMove(at: location, released: released)

        case let .modifierMouseResizeDragged(location):
            handler.queueModifierMouseResize(at: location)

        case let .modifierMouseResizeReleased(location):
            handler.endModifierMouseResize(at: location)

        case let .mouseMoved(location, modifiersRawValue, windowIdUnderPointer):
            handler.dispatchMouseMoved(
                at: location,
                modifiersRawValue: modifiersRawValue,
                windowIdUnderPointer: windowIdUnderPointer
            )

        case let .mouseScroll(payload):
            handler.dispatchScrollWheel(payload)

        default:
            break
        }
    }

    private func handleLifecycleIntakeEvent(_ event: IntakeEvent, controller: WMController) {
        switch event {
        case .activeSpaceChanged:
            controller.serviceLifecycleManager.handleActiveSpaceDidChange()

        case let .display(event):
            controller.serviceLifecycleManager.monitorConfiguration.handle(event)

        case let .nativeFullscreenTransitionExpired(originalToken, generation):
            _ = controller.workspaceManager.expireNativeFullscreenTransition(
                originalToken: originalToken,
                generation: generation
            )

        case let .secureInputStateMayHaveChanged(session):
            handleSecureInputNotification(session: session, controller: controller)

        case .systemSleep:
            _ = controller.workspaceManager.recordReconcileEvent(.systemSleep(source: .service))
            controller.mouseEventHandler.suspendMultitouchForSleep()
            ConfigScriptEventObservers.systemSlept(controller: controller)

        case .systemWake:
            controller.serviceLifecycleManager.handleSystemWake()
            ConfigScriptEventObservers.systemWoke(controller: controller)

        default:
            preconditionFailure("Unexpected non-lifecycle intake event")
        }
    }

    private func handleHotkeyInvocation(_ invocation: HotkeyInvocation, sequence: UInt64, controller: WMController) {
        InputTrace.record(
            "hotkey.dispatch.begin seq=\(sequence)"
                + " source=\(TraceFormat.token(controller.workspaceManager.selectedManagedToken))"
                + " repeat=\(invocation.trigger?.isRepeat.description ?? "unknown")"
                + " cmd=\(invocation.command.displayName)"
        )
        let result = CommandHandler.handleHotkeyInvocation(invocation, controller: controller)
        InputTrace.record(
            "hotkey.dispatch.end seq=\(sequence)"
                + " selected=\(TraceFormat.token(controller.workspaceManager.selectedManagedToken))"
                + " pending=\(TraceFormat.token(controller.workspaceManager.pendingFocusedToken))"
                + " result=\(result)"
        )
    }

    private func handleSecureInputNotification(session: UInt32, controller: WMController) {
        guard controller.secureInputMonitor.recordNotification(session: session) else { return }
        controller.hotkeys.resetTransientInputState()
        controller.secureInputMonitor.refresh()
    }

    private func acceptsCallbackGeneration(_ callbackGeneration: UInt64?, pid: pid_t) -> Bool {
        guard let callbackGeneration else { return true }
        return callbackGenerationProvider(pid) == callbackGeneration
    }

    private func handleAppVisibility(
        _ visibility: AppVisibilityTrace.Visibility,
        pid: pid_t,
        sequence: UInt64,
        controller: WMController
    ) {
        AppVisibilityTrace.record(
            .intake,
            pid: pid,
            visibility: visibility,
            outcome: .dispatched,
            intakeSequence: sequence,
            source: .service
        )
        switch visibility {
        case .hidden: controller.axEventHandler.handleAppHidden(pid: pid, source: .service)
        case .visible: controller.axEventHandler.handleNativeAppUnhide(pid: pid)
        }
    }

    private func handleApplicationIntakeEvent(
        _ event: ApplicationIntakeEvent,
        sequence: UInt64,
        controller: WMController
    ) {
        switch event {
        case let .activated(pid):
            AppAXContextRegistry.contexts[pid]?.restoreEnhancedUIIfIdle()
            controller.axEventHandler.handleAppActivation(
                pid: pid,
                source: .workspaceDidActivateApplication
            )

        case let .deactivated(pid):
            controller.axEventHandler.handleAppDeactivated(pid: pid)

        case let .hidden(pid):
            handleAppVisibility(.hidden, pid: pid, sequence: sequence, controller: controller)

        case let .launched(pid):
            controller.axEventHandler.handleAppLaunched(pid: pid)

        case let .terminated(pid, frontmostPID):
            controller.axEventHandler.handleAppTerminated(
                pid: pid,
                frontmostPID: frontmostPID
            )

        case let .unhidden(pid):
            handleAppVisibility(.visible, pid: pid, sequence: sequence, controller: controller)
        }
    }

    private func handleAXWindowIntakeEvent(_ event: AXWindowIntakeEvent, sequence: UInt64, controller: WMController) {
        switch event {
        case let .focusedWindowChanged(pid, callbackGeneration):
            guard acceptsCallbackGeneration(callbackGeneration, pid: pid) else { return }
            controller.axEventHandler.handleAppActivation(
                pid: pid,
                source: .focusedWindowChanged,
                callbackGeneration: callbackGeneration
            )

        case let .windowDestroyed(pid, axRef, callbackGeneration):
            guard acceptsCallbackGeneration(callbackGeneration, pid: pid) else { return }
            controller.axEventHandler.handleRemoved(
                pid: pid,
                winId: axRef.windowId,
                axRef: axRef,
                callbackGeneration: callbackGeneration
            )

        case let .windowMiniaturized(pid, axRef, callbackGeneration):
            guard acceptsCallbackGeneration(callbackGeneration, pid: pid) else { return }
            controller.axEventHandler.handleWindowMinimized(pid: pid, axRef: axRef, minimized: true, sequence: sequence)

        case let .windowDeminiaturized(pid, axRef, callbackGeneration):
            guard acceptsCallbackGeneration(callbackGeneration, pid: pid) else { return }
            controller.axEventHandler.handleWindowMinimized(
                pid: pid,
                axRef: axRef,
                minimized: false,
                sequence: sequence
            )

        case let .titleChanged(pid, windowId, callbackGeneration):
            guard acceptsCallbackGeneration(callbackGeneration, pid: pid) else { return }
            controller.axEventHandler.handleWindowTitleChanged(windowId: windowId, pid: pid)
        }
    }
}
