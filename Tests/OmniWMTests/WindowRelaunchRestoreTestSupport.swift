// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class ManualClock {
    var now = ContinuousClock.now
}

@MainActor
struct RelaunchFixture {
    let controller: WMController
    let first: WorkspaceDescriptor.ID
    let second: WorkspaceDescriptor.ID
    let third: WorkspaceDescriptor.ID
    let clock = ManualClock()

    var manager: WorkspaceManager {
        controller.workspaceManager
    }

    var engine: NiriLayoutEngine? {
        controller.niriEngine
    }

    init(bootRestoreCatalog: PersistedWindowRestoreCatalog? = nil, restoresReopenedApps: Bool = true) throws {
        controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMWindowRelaunchRestore",
            bootRestoreCatalog: bootRestoreCatalog
        )
        controller.settings.workspaces.restoreReopenedAppWindows = restoresReopenedApps
        let manager = controller.workspaceManager
        first = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        second = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        third = try XCTUnwrap(manager.workspaceId(for: "3", createIfMissing: true))
        controller.niriLayoutHandler.enableNiriLayout()
        let clock = clock
        manager.persistedRestoreCatalogStore.now = { clock.now }
    }

    func admit(
        pid: pid_t,
        windowId: Int,
        title: String,
        bundleId: String = "com.example.relaunch",
        to workspaceId: WorkspaceDescriptor.ID
    ) -> WindowToken {
        manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId,
            managedReplacementMetadata: metadata(title: title, bundleId: bundleId, workspaceId: workspaceId)
        )
    }

    func metadata(
        title: String,
        bundleId: String = "com.example.relaunch",
        workspaceId: WorkspaceDescriptor.ID
    ) -> ManagedReplacementMetadata {
        ManagedReplacementMetadata(
            bundleId: bundleId,
            workspaceId: workspaceId,
            mode: .tiling,
            role: kAXWindowRole as String,
            subrole: kAXStandardWindowSubrole as String,
            title: title,
            windowLevel: 0,
            parentWindowId: nil,
            frame: nil
        )
    }

    func layout(_ workspaceId: WorkspaceDescriptor.ID, capturingPlacements: Bool = true) {
        let placements = manager.withBatchedLayoutBuild {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [workspaceId])
        }.first?.niriRestorePlacements ?? [:]
        if capturingPlacements {
            manager.setNiriRestorePlacements(placements)
        }
    }

    func stack(_ token: WindowToken, into anchor: WindowToken, in workspaceId: WorkspaceDescriptor.ID) throws {
        let engine = try XCTUnwrap(engine)
        let window = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
        let anchorNode = try XCTUnwrap(engine.findNode(for: anchor, in: workspaceId))
        let column = try XCTUnwrap(engine.column(of: anchorNode))
        var state = ViewportState()
        XCTAssertTrue(manager.withEngineMutationScope {
            engine.consumeWindow(
                window, into: column, enteringFrom: .down, context: interactionContext(workspaceId), state: &state
            )
        })
    }

    func moveColumn(containing token: WindowToken, to index: Int, in workspaceId: WorkspaceDescriptor.ID) throws {
        let engine = try XCTUnwrap(engine)
        let node = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
        let column = try XCTUnwrap(engine.column(of: node))
        var state = ViewportState()
        XCTAssertTrue(manager.withEngineMutationScope {
            engine.moveColumn(
                column, target: .index(index + 1), context: interactionContext(workspaceId), state: &state
            )
        })
    }

    private func interactionContext(_ workspaceId: WorkspaceDescriptor.ID) -> NiriInteractionContext {
        NiriInteractionContext(
            workspaceId: workspaceId,
            motion: .disabled,
            workingFrame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            gaps: 0,
            orientation: .horizontal
        )
    }

    func setColumnSizing(
        _ state: NiriContainerSizingState,
        of token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID
    ) throws {
        let engine = try XCTUnwrap(engine)
        let node = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
        let column = try XCTUnwrap(engine.column(of: node))
        manager.withEngineMutationScope {
            column.width = state.width
            column.presetWidthIdx = state.presetWidthIndex
            column.isFullWidth = state.isFullWidth
            column.savedWidth = state.savedWidth
            column.hasManualSingleWindowWidthOverride = state.hasManualSingleWindowWidthOverride
            column.height = state.height
            column.isFullHeight = state.isFullHeight
            column.savedHeight = state.savedHeight
            column.hasManualSingleWindowHeightOverride = state.hasManualSingleWindowHeightOverride
        }
    }

    func keepExistingWindowSizes(observedWidth: CGFloat) {
        controller.settings.niri.keepExistingWindowWidth = true
        controller.applyNiriStripPolicies()
        controller.axEventHandler.frameObservations.observedFrame = { _ in
            CGRect(x: 0, y: 0, width: observedWidth, height: 240)
        }
    }

    func columnTokens(containing token: WindowToken, in workspaceId: WorkspaceDescriptor.ID) -> [WindowToken] {
        guard let engine,
              let node = engine.findNode(for: token, in: workspaceId)
        else { return [] }
        return engine.column(of: node)?.windowNodes.map(\.token) ?? []
    }

    func name(of workspaceId: WorkspaceDescriptor.ID) throws -> String {
        try XCTUnwrap(manager.workspaceCatalog.name(for: workspaceId))
    }

    func savedWorkspaceNames(ofPid pid: pid_t) -> [String] {
        manager.flushPersistedWindowRestoreCatalogNow()
        return controller.settings.loadPersistedWindowRestoreCatalog().entries
            .filter { $0.identity?.pid == pid }
            .map(\.restoreIntent.workspaceName)
    }

    func relaunch(after delay: Duration) -> WindowToken {
        _ = admit(pid: 941, windowId: 541, title: "Thread A", to: second)
        controller.axEventHandler.handleAppTerminated(pid: 941)
        clock.now += delay
        return admit(pid: 942, windowId: 542, title: "Thread A", to: first)
    }

    func relaunchAfterQuittingTwoWindows() -> WindowToken {
        _ = admit(pid: 921, windowId: 521, title: "Alpha", to: second)
        _ = admit(pid: 921, windowId: 522, title: "Beta", to: third)
        controller.axEventHandler.handleAppTerminated(pid: 921)
        return admit(pid: 922, windowId: 523, title: "Launch", to: first)
    }
}
